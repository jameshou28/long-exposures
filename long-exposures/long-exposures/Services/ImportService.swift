//
//  ImportService.swift
//  long-exposures
//
//  Turns a clip on disk into small preview frames plus the timestamps needed to
//  read the same frames again at full resolution. Full-res frames are never kept
//  in memory: 167 of them is ~1.4 GB at 1080p and ~5.5 GB at 4K.
//

import Foundation
import AVFoundation
import CoreImage
import CoreVideo

enum ImportError: LocalizedError {
    case photosAccessDenied
    case noPairedVideo
    case noVideoTrack
    case noFrames
    case readerFailed(String)

    var errorDescription: String? {
        switch self {
        case .photosAccessDenied: return "Lapse can't add to your Photos. Allow it in Settings."
        case .noPairedVideo: return "That Live Photo has no video attached."
        case .noVideoTrack: return "That file has no readable video."
        case .noFrames: return "No frames could be read from that clip."
        case .readerFailed(let reason): return "Couldn't read the clip: \(reason)"
        }
    }
}

/// what the trim screen needs to know before anything is decoded.
nonisolated struct ClipInfo: Sendable {
    let duration: Double
    let estimatedFrames: Int
    var needsTrim: Bool { estimatedFrames > ImportService.maxFrames }
}

/// a clip on disk plus the exact frames picked from it.
nonisolated struct ImportedClip: @unchecked Sendable {
    let url: URL
    let times: [CMTime]
    let previews: [CVPixelBuffer]
}

nonisolated struct ImportService: Sendable {

    /// most frames one exposure can use. Longer selections are sampled evenly.
    static let maxFrames = 167
    static let previewLongEdge: CGFloat = 720

    func info(for url: URL) async throws -> ClipInfo {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ImportError.noVideoTrack
        }
        let (range, rate) = try await track.load(.timeRange, .nominalFrameRate)
        let duration = range.end.seconds.isFinite ? max(0, range.end.seconds) : 0
        return ClipInfo(duration: duration,
                        estimatedFrames: Int((duration * Double(rate)).rounded()))
    }

    /// decodes the clip once, keeping at most `maxFrames` small frames spread
    /// evenly over `seconds` (nil = the whole clip).
    @concurrent
    func importClip(from url: URL, seconds: ClosedRange<Double>? = nil,
                    context: CIContext = CIContext(options: [.cacheIntermediates: false]),
                    onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> ImportedClip {
        let whole = 0...(try await info(for: url)).duration
        let range = (seconds ?? whole).clamped(to: whole)
        let start = range.lowerBound
        let length = max(range.upperBound - start, .ulpOfOne)
        let due = (0..<Self.maxFrames).map { start + Double($0) * length / Double(Self.maxFrames) }
        let reader = try await ClipReader(url: url, picks: due, end: range.upperBound,
                                          longEdgeCap: Self.previewLongEdge, context: context)

        var times: [CMTime] = []
        var previews: [CVPixelBuffer] = []
        for target in due {
            try Task.checkCancellation()
            guard let (buffer, time) = try reader.nextFrame(from: target) else {
                // when jumping, this only means nothing new was on screen at this point
                if reader.isJumping { continue } else { break }
            }
            if let last = times.last, time <= last { continue }
            previews.append(buffer)
            times.append(time)
            onProgress?(min(1, (time.seconds - start) / length))
        }
        guard !times.isEmpty else { throw ImportError.noFrames }
        return ImportedClip(url: url, times: times, previews: previews)
    }

    /// reads back the exact frames of a saved edit.
    @concurrent
    func reopen(_ url: URL, times: [Double],
                onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> ImportedClip {
        let reader = try await ClipReader(url: url, picks: times, end: (times.last ?? 0) + 0.05,
                                          longEdgeCap: Self.previewLongEdge,
                                          context: CIContext(options: [.cacheIntermediates: false]))
        var found: [CMTime] = []
        var previews: [CVPixelBuffer] = []
        for time in times {
            guard let (buffer, actual) = try reader.nextFrame(from: time) else { throw ImportError.noFrames }
            previews.append(buffer)
            found.append(actual)
            onProgress?(Double(found.count) / Double(times.count))
        }
        guard !found.isEmpty else { throw ImportError.noFrames }
        return ImportedClip(url: url, times: found, previews: previews)
    }

    /// clips bigger than this aren't kept: the exposure is saved, but can't be edited later.
    static let maxKeptBytes = 400_000_000

    /// copies the part of a clip covering `times` to `destination`, without re-encoding.
    /// Returns the times within the copy, or nil if it would be too big to keep.
    @concurrent
    static func keepClip(_ url: URL, times: [Double], at destination: URL) async throws -> [Double]? {
        guard let first = times.first, let last = times.last else { return nil }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let (duration, rate) = try await (asset.load(.duration).seconds, track.load(.nominalFrameRate))
        let bytes = Double((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let start = max(0, first - 0.001)
        let end = min(duration, last + 3 / Double(max(rate, 1)))
        let share = (end - start) / max(duration, .ulpOfOne)
        guard bytes * share < Double(maxKeptBytes) else { return nil }

        var kept = destination
        if share > 0.9 {
            try FileManager.default.copyItem(at: url, to: kept) // shares its storage on APFS
        } else {
            guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return nil }
            export.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600_000),
                                           end: CMTime(seconds: end, preferredTimescale: 600_000))
            export.outputURL = kept
            export.outputFileType = .mov
            await export.export()
            guard export.status == .completed else { throw export.error ?? ImportError.noFrames }
        }
        // it's a copy of something already in Photos, so keep it out of iCloud backups
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? kept.setResourceValues(values)
        return share > 0.9 ? times : times.map { $0 - start }
    }

    /// rm a file from temp directory
    static func removeTempFile(_ url: URL) {
        let tempDir = FileManager.default.temporaryDirectory.standardizedFileURL.path
        guard url.standardizedFileURL.path.hasPrefix(tempDir) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func newTempURL(extension ext: String = "mov") -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(ext.isEmpty ? "mov" : ext)
    }

    /// cleanup of leftover temp video files from earlier runs
    static func purgeTempVideos() {
        let fm = FileManager.default
        let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]
        guard let contents = try? fm.contentsOfDirectory(at: fm.temporaryDirectory,
                                                         includingPropertiesForKeys: nil) else { return }
        for url in contents where videoExtensions.contains(url.pathExtension.lowercased()) {
            try? fm.removeItem(at: url)
        }
    }
}

/// Reads a clip front to back, one frame at a time, jumping between picks when
/// they are far apart. Skipped frames stay as decoder-owned YUV; only the frames
/// asked for are rendered to BGRA: upright, scaled, and SDR even if the clip is HDR.
nonisolated final class ClipReader {

    /// slack so timestamp rounding can't skip a frame
    private static let slack = 0.0005

    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let outputSettings: [String: Any]
    private let end: Double
    /// set when every pick gets its own reader; how long each one reads for
    private let jumpWindow: Double?
    var isJumping: Bool { jumpWindow != nil }
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private let transform: CGAffineTransform
    private let imageOptions: [CIImageOption: Any]
    private let longEdgeCap: CGFloat?
    private let context: CIContext

    /// `picks` are the ascending times the caller will ask for.
    init(url: URL, picks: [Double], end: Double, longEdgeCap: CGFloat?, context: CIContext) async throws {
        asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ImportError.noVideoTrack
        }
        self.track = track
        self.end = end
        let (transform, formats, traits, rate) = try await track.load(
            .preferredTransform, .formatDescriptions, .mediaCharacteristics, .nominalFrameRate)
        let isHDR = traits.contains(.containsHDRVideo)

        outputSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(isHDR
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                : kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
        ]
        // camera clips have a keyframe about every second, so past that it's
        // quicker to jump to each pick than to decode everything in between
        let spread = (picks.last ?? 0) - (picks.first ?? 0)
        jumpWindow = spread > Double(picks.count) ? 4 / Double(max(rate, 1)) : nil

        self.transform = transform
        self.longEdgeCap = longEdgeCap
        self.context = context
        if isHDR {
            imageOptions = [.toneMapHDRtoSDR: true]
        } else {
            // SDR code values are shown as-is; only the primaries matter (iPhones shoot P3).
            let primaries = formats.first.flatMap {
                CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries)
            } as? String
            let isP3 = primaries == kCMFormatDescriptionColorPrimaries_P3_D65 as String
            imageOptions = [.colorSpace: CGColorSpace(name: isP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!]
        }
    }

    deinit { reader?.cancelReading() }

    private func open(at seconds: Double) throws {
        reader?.cancelReading()
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ImportError.readerFailed("unsupported format") }
        reader.add(output)

        func time(_ seconds: Double) -> CMTime { CMTime(seconds: max(0, seconds), preferredTimescale: 600_000) }
        // The frame on screen at the start is relabelled with the start time.
        // Starting a little early makes it too old to be picked by mistake.
        reader.timeRange = CMTimeRange(start: time(seconds - 4 * Self.slack),
                                       end: time(jumpWindow.map { seconds + $0 } ?? end + Self.slack))
        guard reader.startReading() else {
            throw ImportError.readerFailed(reader.error?.localizedDescription ?? "could not start")
        }
        (self.reader, self.output) = (reader, output)
    }

    /// skips ahead to the first frame at or after `seconds`. nil at the end of the clip.
    func nextFrame(from seconds: Double) throws -> (CVPixelBuffer, CMTime)? {
        if reader == nil || jumpWindow != nil { try open(at: seconds) }
        guard let reader, let output else { return nil }
        while true {
            try Task.checkCancellation()
            var reachedEnd = false
            let frame: (CVPixelBuffer, CMTime)? = try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else {
                    reachedEnd = true
                    return nil
                }
                let time = CMSampleBufferGetPresentationTimeStamp(sample)
                guard let source = CMSampleBufferGetImageBuffer(sample),
                      time.seconds >= seconds - Self.slack else { return nil }
                return (try render(source), time)
            }
            if let frame { return frame }
            if reachedEnd {
                if reader.status == .failed {
                    throw ImportError.readerFailed(reader.error?.localizedDescription ?? "reader failed")
                }
                return nil
            }
        }
    }

    private func render(_ source: CVPixelBuffer) throws -> CVPixelBuffer {
        var image = CIImage(cvPixelBuffer: source, options: imageOptions)
        // preferredTransform is y-down, core image is y-up: flip, rotate, flip back.
        let flip = CGAffineTransform(scaleX: 1, y: -1)
        image = image.transformed(by: flip.concatenating(transform).concatenating(flip))

        let longEdge = max(image.extent.width, image.extent.height)
        let scale = min(1, (longEdgeCap ?? longEdge) / longEdge)
        if scale < 1 {
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale),
                                      highQualityDownsample: true)
        }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX,
                                                        y: -image.extent.minY))
        let width = max(1, Int(image.extent.width + 0.001))
        let height = max(1, Int(image.extent.height + 0.001))
        guard let target = CVPixelBuffer.bgra(width: width, height: height) else {
            throw ImportError.readerFailed("out of memory")
        }
        context.render(image, to: target, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return target
    }
}

extension CVPixelBuffer {
    /// a GPU-shareable buffer. Big ones are recycled: the GPU driver keeps every new
    /// one mapped for a while, which added up to 1 GB over a 4K export.
    nonisolated static func bgra(width: Int, height: Int) -> CVPixelBuffer? {
        if max(width, height) > Int(ImportService.previewLongEdge) {
            return FramePool.shared.buffer(width: width, height: height)
        }
        var output: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                            FramePool.attributes(width: width, height: height), &output)
        return output
    }
}

/// Recycles full-size frames. Only the latest size is kept, and exports use one size.
nonisolated final class FramePool: @unchecked Sendable {
    static let shared = FramePool()

    private let lock = NSLock()
    private var pool: CVPixelBufferPool?
    private var size = (width: 0, height: 0)

    func buffer(width: Int, height: Int) -> CVPixelBuffer? {
        lock.withLock {
            if pool == nil || size != (width, height) {
                pool = nil
                CVPixelBufferPoolCreate(kCFAllocatorDefault, nil,
                                        Self.attributes(width: width, height: height), &pool)
                size = (width, height)
            }
            guard let pool else { return nil }
            var output: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output)
            return output
        }
    }

    /// lets go of the spare buffers once an export is done.
    func drain() { lock.withLock { pool = nil } }

    static func attributes(width: Int, height: Int) -> CFDictionary {
        [
            kCVPixelBufferPixelFormatTypeKey: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true
        ] as CFDictionary
    }
}
