//
//  EditorViewModel.swift
//  long-exposures
//
//  drives the interactive editor
//

import Foundation
import Observation
import UIKit

@Observable
@MainActor
final class EditorViewModel {

    @ObservationIgnored private let frameStore: FrameStore
    @ObservationIgnored private let engine: BlendEngine
    @ObservationIgnored private let library: LibraryStore

    private(set) var thumbnails: [UIImage] = []
    private(set) var previewError: String?

    /// blend control: -1 = darken (min), 0 = average, +1 = lighten (max)
    var blendBias: Double = 0 {
        didSet { if blendBias != oldValue { edited() } }
    }
    /// frame selection
    var selectionStart: Int = 0 {
        didSet { if selectionStart != oldValue { edited() } }
    }
    var selectionEnd: Int = 0 {
        didSet { if selectionEnd != oldValue { edited() } }
    }
    var selection: ClosedRange<Int> {
        min(selectionStart, selectionEnd)...max(selectionStart, selectionEnd)
    }
    var frameCount: Int { frameStore.previewFrames.count }

    /// frame alignment
    var registrationEnabled = false {
        didSet {
            guard registrationEnabled != oldValue else { return }
            frameStore.setRegistration(enabled: registrationEnabled)
            edited()
        }
    }
    /// exposure normalizing
    var normalizationEnabled = false {
        didSet {
            guard normalizationEnabled != oldValue else { return }
            frameStore.setNormalization(enabled: normalizationEnabled)
            edited()
        }
    }
    /// smooth motion
    var interpolationEnabled = false {
        didSet {
            guard interpolationEnabled != oldValue else { return }
            frameStore.setInterpolation(enabled: interpolationEnabled)
            if !interpolationEnabled { flowUnavailable = false }
            edited()
        }
    }
    private(set) var flowUnavailable = false

    private(set) var isBlending = false

    /// shows a single unblended frame while held
    var isComparing = false {
        didSet {
            guard isComparing != oldValue else { return }
            compareImage = isComparing ? frameStore.previewImage(at: centreFrame) : nil
        }
    }
    private var blendedImage: UIImage?
    private var compareImage: UIImage?
    var previewImage: UIImage? { compareImage ?? blendedImage }
    private var centreFrame: Int {
        selection.lowerBound + RegistrationService.referenceIndex(frameCount: selection.count)
    }

    // export state
    private(set) var isExporting = false
    private(set) var exportProgress: Double = 0
    private(set) var exportMessage: String?
    var exportResolution: ExportResolution = .full {
        didSet { if exportResolution != oldValue { discardImage() } }
    }
    /// the finished build-up video. Cleared by any edit so it can't go stale.
    private(set) var videoURL: URL?
    /// the current edit's file in the library, once saved
    private(set) var savedImageURL: URL?
    /// kept after saving, so saving it somewhere else doesn't render it again
    @ObservationIgnored private var finalImage: CGImage?
    @ObservationIgnored private var hasEdits = false
    var hasUnsavedEdits: Bool { hasEdits && savedImageURL == nil }

    /// build-up video tuning: ~4s body + ~1s tail at 30fps
    private static let videoFPS = 30
    private static let videoLongEdgeCap: CGFloat = 1080

    /// the last preview's totals, so moving the blend control only re-resolves
    @ObservationIgnored private var accumulated: (key: PreviewKey, totals: BlendAccumulator)?
    @ObservationIgnored private var blendTask: Task<Void, Never>?
    @ObservationIgnored private var needsBlend = false

    private struct PreviewKey: Hashable {
        let selection: ClosedRange<Int>
        let aligned, matched, smoothed: Bool
    }

    init(frameStore: FrameStore, engine: BlendEngine, library: LibraryStore, settings: AppSettings) {
        self.frameStore = frameStore
        self.engine = engine
        self.library = library
        thumbnails = frameStore.makeThumbnails()
        blendBias = Double(settings.defaultMode.bias)
        exportResolution = settings.defaultResolution
        selectionEnd = max(0, frameStore.previewFrames.count - 1)
        edited()
        hasEdits = false
    }

    /// stops work in flight and deletes the clip and temp video. Call when the editor closes.
    func close() {
        blendTask?.cancel()
        discardVideo()
        frameStore.close()
    }

    /// iOS refuses GPU work in the background, so a blend caught there is dropped,
    /// along with whatever it was still measuring, and started again on return.
    func enteredBackground() {
        guard isBlending else { return }
        blendTask?.cancel()
        frameStore.discardMeasurements()
        needsBlend = true
    }

    func becameActive() {
        guard needsBlend || previewError != nil else { return }
        needsBlend = false
        scheduleBlend()
    }

    private func edited() {
        hasEdits = true
        discardImage()
        discardVideo()
        scheduleBlend()
    }

    private func discardImage() {
        finalImage = nil
        savedImageURL = nil
        exportMessage = nil
    }

    private func discardVideo() {
        if let videoURL { ImportService.removeTempFile(videoURL) }
        videoURL = nil
    }

    private func scheduleBlend() {
        guard frameCount > 0 else { return }
        blendTask?.cancel()
        blendTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(15))
            guard !Task.isCancelled else { return }
            await self?.blend()
        }
    }

    private func blend() async {
        let key = PreviewKey(selection: selection, aligned: registrationEnabled,
                             matched: normalizationEnabled, smoothed: interpolationEnabled)
        let bias = Float(blendBias)
        isBlending = true
        // a cancelled blend has already been replaced, and that one owns the flag
        defer { if !Task.isCancelled { isBlending = false } }

        do {
            let totals: BlendAccumulator
            if let accumulated, accumulated.key == key {
                totals = accumulated.totals
            } else {
                let interpolation = await frameStore.interpolation(for: key.selection)
                try Task.checkCancellation()
                flowUnavailable = key.smoothed && interpolation == nil
                let stream = await frameStore.previewStream(for: key.selection)
                try Task.checkCancellation()
                totals = try await engine.accumulate(BlendFeed(stream: stream, interpolation: interpolation))
            }
            let image = try await engine.resolve(totals, bias: bias)
            try Task.checkCancellation()
            accumulated = (key, totals) // only once it has resolved: a failed one stays failed
            blendedImage = UIImage(cgImage: image)
            previewError = nil
        } catch {
            guard !Task.isCancelled else { return }
            accumulated = nil
            previewError = error.localizedDescription
        }
    }

    // MARK: export

    /// re-reads the clip at export size and blends the selection.
    func renderFinal() async throws -> CGImage {
        let selection = selection
        let bias = Float(blendBias)
        let count = Double(selection.count)
        let feed = try await feed(for: selection, longEdgeCap: exportResolution.longEdgeCap)
        let totals = try await engine.accumulate(feed) { [weak self] done in
            Task { @MainActor [weak self] in self?.exportProgress = Double(done) / count }
        }
        return try await engine.resolve(totals, bias: bias)
    }

    private func feed(for selection: ClosedRange<Int>, longEdgeCap: CGFloat?) async throws -> BlendFeed {
        let interpolation = await frameStore.interpolation(for: selection)
        let stream = try await frameStore.fullResolutionStream(for: selection, longEdgeCap: longEdgeCap)
        return BlendFeed(stream: stream, interpolation: interpolation)
    }

    func export(saveToPhotos: Bool) async {
        guard !isExporting else { return }
        beginExport("Rendering…")
        defer { isExporting = false }

        let image: CGImage
        do {
            if let finalImage { image = finalImage } else { image = try await renderFinal() }
            finalImage = image
            if savedImageURL == nil {
                let saved = try library.add(image: image, modeLabel: BlendMode.label(forBias: Float(blendBias)),
                                            frameCount: selection.count)
                savedImageURL = library.imageURL(for: saved)
            }
            exportMessage = "Saved in Lapse."
        } catch {
            exportMessage = "Couldn't save: \(error.localizedDescription)"
            return
        }
        guard saveToPhotos else { return }
        do {
            try await ExportService.saveToPhotos(image)
            exportMessage = "Saved to Photos, and in Lapse."
        } catch {
            exportMessage = "Saved in Lapse, but not to Photos. \(error.localizedDescription)"
        }
    }

    /// Renders build up vid
    func exportVideo() async {
        guard !isExporting else { return }
        guard selection.count >= 2 else {
            exportMessage = "Select at least two frames for a build-up video."
            return
        }
        discardVideo()
        beginExport("Rendering build-up video…")
        defer { isExporting = false }

        do {
            let fps = Self.videoFPS
            let renderer = BuildUpVideoRenderer(
                engine: engine,
                feed: try await feed(for: selection, longEdgeCap: Self.videoLongEdgeCap),
                frameCount: selection.count, bias: Float(blendBias), maxBodyFrames: fps * 4)
            videoURL = try await VideoExportService().encode(
                totalFrames: renderer.steps.count + fps, fps: fps,
                frameProvider: { try await renderer.composite(at: $0) },
                onProgress: { [weak self] fraction in
                    Task { @MainActor [weak self] in self?.exportProgress = fraction }
                })
            exportMessage = "Build-up video ready."
        } catch {
            exportMessage = "Couldn't make the video: \(error.localizedDescription)"
        }
    }

    func saveVideoToPhotos() async {
        guard let videoURL, !isExporting else { return }
        beginExport("Saving video…") // keeps the sheet up, so the file outlives the save
        defer { isExporting = false }
        do {
            try await ExportService.saveVideoToPhotos(videoURL)
            exportMessage = "Video saved to Photos."
        } catch {
            exportMessage = "Couldn't save the video. \(error.localizedDescription)"
        }
    }

    private func beginExport(_ message: String) {
        isExporting = true
        exportProgress = 0
        exportMessage = message
    }
}
