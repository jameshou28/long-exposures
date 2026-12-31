//
//  FrameStore.swift
//  long-exposures
//
//  The clip being edited: small preview frames in memory, the video itself on
//  disk. Hands out streams of processed frames (aligned, exposure matched).
//

import Foundation
import AVFoundation
import CoreVideo
import CoreImage
import Observation
import UIKit

/// Frames pulled one at a time by a single consumer.
nonisolated final class FrameStream: @unchecked Sendable {
    private let pull: () throws -> CVPixelBuffer?
    init(_ pull: @escaping () throws -> CVPixelBuffer?) { self.pull = pull }
    func next() throws -> CVPixelBuffer? { try autoreleasepool { try pull() } }
}

/// One per clip, never reused: measurements finish on their own schedule, and a
/// late result must not land in the next clip's caches.
@Observable
@MainActor
final class FrameStore {

    private(set) var previewFrames: [CVPixelBuffer] = []
    private(set) var isRegistered = false
    private(set) var isNormalized = false
    private(set) var isInterpolated = false

    @ObservationIgnored private var sourceURL: URL?
    @ObservationIgnored private var times: [CMTime] = []

    // every frame is different, so cached intermediates would only cost memory
    @ObservationIgnored private let ciContext = CIContext(options: [.cacheIntermediates: false])
    @ObservationIgnored private let registration = RegistrationService()
    @ObservationIgnored private let normalization = NormalizationService()
    @ObservationIgnored private let opticalFlow = OpticalFlowService()
    @ObservationIgnored private var transformCache: [Int: [FrameTransform]] = [:]
    // measured once per clip; edits made meanwhile wait for the same pass
    @ObservationIgnored private var flowPass: Task<[FlowField?], Never>?
    @ObservationIgnored private var meanPass: Task<[SIMD3<Float>], Never>?

    /// takes ownership of the clip's file if it's a temp file; `close()` deletes it.
    init(_ clip: ImportedClip) {
        sourceURL = clip.url
        times = clip.times
        previewFrames = clip.previews
    }

    func close() {
        if let sourceURL { ImportService.removeTempFile(sourceURL) }
        sourceURL = nil
        previewFrames = []
        discardMeasurements()
    }

    /// keeps the clip for later editing. Returns the frame times within the copy.
    func keepClip(at destination: URL) async throws -> [Double]? {
        guard let sourceURL else { return nil }
        return try await ImportService.keepClip(sourceURL, times: times.map(\.seconds), at: destination)
    }

    func discardMeasurements() {
        flowPass?.cancel()
        flowPass = nil
        meanPass?.cancel()
        meanPass = nil
        transformCache.removeAll()
    }

    func setRegistration(enabled: Bool) { isRegistered = enabled }
    func setNormalization(enabled: Bool) { isNormalized = enabled }
    func setInterpolation(enabled: Bool) { isInterpolated = enabled }

    /// preview-res frames for range, processed as they are pulled.
    func previewStream(for range: ClosedRange<Int>) async -> FrameStream {
        // taken before the await: closing the editor empties `previewFrames` meanwhile
        let box = PixelBufferBox(buffers: Array(previewFrames[range]))
        let process = await processor(for: range)
        var index = 0
        return FrameStream {
            guard index < box.buffers.count else { return nil }
            defer { index += 1 }
            return process(box.buffers[index], range.lowerBound + index)
        }
    }

    /// the same frames re-read from the clip, at full res or capped to `longEdgeCap`.
    func fullResolutionStream(for range: ClosedRange<Int>, longEdgeCap: CGFloat?) async throws -> FrameStream {
        guard let sourceURL else { throw ImportError.noFrames }
        let wanted = times[range].map(\.seconds)
        let process = await processor(for: range)
        let reader = try await ClipReader(url: sourceURL, picks: wanted, end: (wanted.last ?? 0) + 0.05,
                                          longEdgeCap: longEdgeCap, context: ciContext)
        var index = 0
        return FrameStream {
            guard index < wanted.count else { return nil }
            guard let (buffer, _) = try reader.nextFrame(from: wanted[index]) else {
                throw ImportError.readerFailed("the clip ended early")
            }
            defer { index += 1 }
            return process(buffer, range.lowerBound + index)
        }
    }

    /// align + exposure match for one frame, measured on previews and applied at any size.
    private func processor(for range: ClosedRange<Int>) async
        -> (CVPixelBuffer, Int) -> CVPixelBuffer {
        let reference = range.lowerBound + RegistrationService.referenceIndex(frameCount: range.count)
        let transforms = isRegistered && range.count > 1 ? await transforms(reference: reference) : nil
        let means = isNormalized && range.count > 1 ? await exposureMeans() : nil
        let (registration, normalization, context) = (registration, normalization, ciContext)

        return { buffer, index in
            var frame = buffer
            if let transforms {
                frame = registration.apply(transforms[index], to: frame, using: context)
            }
            if let means {
                let gain = normalization.gain(from: means[index], to: means[reference])
                frame = normalization.apply(gain, to: frame, using: context)
            }
            return frame
        }
    }

    /// smooth motion
    func interpolation(for range: ClosedRange<Int>) async -> BlendInterpolation? {
        guard isInterpolated, previewFrames.count > 1 else { return nil }
        let flows = await flowFields()
        guard flows.contains(where: { $0 != nil }) else { return nil }

        var shakeDeltas: [SIMD2<Float>] = []
        if isRegistered {
            let reference = range.lowerBound + RegistrationService.referenceIndex(frameCount: range.count)
            let transforms = await transforms(reference: reference)
            shakeDeltas = Self.shakeDeltas(from: transforms, matching: flows)
        }
        return BlendInterpolation(flows: flows, shakeDeltas: shakeDeltas).sliced(to: range)
    }

    private func flowFields() async -> [FlowField?] {
        if let flowPass { return await flowPass.value }
        let (box, service, context) = (PixelBufferBox(buffers: previewFrames), opticalFlow, ciContext)
        let pass = Task.detached(priority: .userInitiated) { service.flows(for: box.buffers, using: context) }
        flowPass = pass
        return await pass.value
    }

    private func exposureMeans() async -> [SIMD3<Float>] {
        if let meanPass { return await meanPass.value }
        let (box, service, context) = (PixelBufferBox(buffers: previewFrames), normalization, ciContext)
        let pass = Task.detached(priority: .userInitiated) { service.means(for: box.buffers, using: context) }
        meanPass = pass
        return await pass.value
    }

    private static func shakeDeltas(from transforms: [FrameTransform],
                                    matching flows: [FlowField?]) -> [SIMD2<Float>] {
        guard transforms.count > 1, transforms.count == flows.count + 1 else { return [] }

        func offset(_ transform: FrameTransform, scaledTo flowWidth: CGFloat) -> SIMD2<Float> {
            guard case let .translation(dx, dy, measuredWidth) = transform,
                  measuredWidth > 0 else { return .zero }
            let scale = flowWidth / measuredWidth
            return SIMD2(Float(dx * scale), Float(-dy * scale))
        }

        return (0..<flows.count).map { i in
            guard let flowWidth = flows[i]?.measuredWidth else { return .zero }
            return offset(transforms[i], scaledTo: flowWidth)
                 - offset(transforms[i + 1], scaledTo: flowWidth)
        }
    }

    private func transforms(reference: Int) async -> [FrameTransform] {
        if let cached = transformCache[reference] { return cached }
        let computed = await registration.transformsOffActor(for: previewFrames, reference: reference)
        if !Task.isCancelled { transformCache[reference] = computed } // a cancelled pass is incomplete
        return computed
    }

    /// one untouched preview frame, for the before/after compare.
    func previewImage(at index: Int) -> UIImage? {
        guard previewFrames.indices.contains(index) else { return nil }
        return image(from: previewFrames[index], longEdge: ImportService.previewLongEdge)
    }

    /// evenly spaced thumbnails for the timeline.
    func makeThumbnails(count: Int = 12, longEdge: CGFloat = 160) -> [UIImage] {
        guard !previewFrames.isEmpty else { return [] }
        return (0..<count).compactMap { slot in
            let index = Int((Double(slot) + 0.5) / Double(count) * Double(previewFrames.count))
            return image(from: previewFrames[min(index, previewFrames.count - 1)], longEdge: longEdge)
        }
    }

    private func image(from buffer: CVPixelBuffer, longEdge: CGFloat) -> UIImage? {
        let source = CIImage(cvPixelBuffer: buffer)
        let scale = min(1, longEdge / max(source.extent.width, source.extent.height))
        let scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ciContext.createCGImage(scaled, from: scaled.extent.integral).map { UIImage(cgImage: $0) }
    }
}
