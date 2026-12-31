//
//  RegistrationService.swift
//  long-exposures
//
//  Aligns handheld frames with core image.
//

import Foundation
import Vision
import CoreImage
import CoreVideo

enum FrameTransform: Sendable {
    case identity
    case translation(dx: CGFloat, dy: CGFloat, measuredWidth: CGFloat)
}

nonisolated struct PixelBufferBox: @unchecked Sendable {
    let buffers: [CVPixelBuffer]
}

nonisolated struct RegistrationService: Sendable {

    /// index of the frame all others are alinged to
    static func referenceIndex(frameCount: Int) -> Int {
        max(0, frameCount / 2)
    }

    /// computes a transform aligning each frame to reference frame.
    /// If the task is cancelled the rest are left as identity; don't keep the result.
    func transforms(for frames: [CVPixelBuffer], reference referenceIndex: Int) -> [FrameTransform] {
        guard frames.count > 1 else { return frames.map { _ in .identity } }
        let refIndex = min(max(0, referenceIndex), frames.count - 1)
        let reference = frames[refIndex]

        return frames.enumerated().map { index, frame in
            guard index != refIndex, !Task.isCancelled else { return .identity }
            return transform(aligning: frame, to: reference)
        }
    }

    /// aligns moving frame to reference frame with a translation estimate
    private func transform(aligning moving: CVPixelBuffer, to reference: CVPixelBuffer) -> FrameTransform {
        let handler = VNSequenceRequestHandler()
        let request = VNTranslationalImageRegistrationRequest(targetedCVPixelBuffer: moving)
        guard (try? handler.perform([request], on: reference)) != nil,
              let observation = request.results?.first as? VNImageTranslationAlignmentObservation
        else { return .identity }

        let t = observation.alignmentTransform
        guard t.tx.isFinite, t.ty.isFinite,
              improvesMatch(dx: Int(t.tx.rounded()), dy: Int(t.ty.rounded()), moving: moving, reference: reference)
        else { return .identity }

        let width = CGFloat(CVPixelBufferGetWidth(moving))
        return .translation(dx: t.tx, dy: t.ty, measuredWidth: width)
    }

    /// Vision now and then reports a huge, wrong shift with full confidence, and one
    /// such frame ruins a blend. A real shift brings the frame closer to the reference.
    func improvesMatch(dx: Int, dy: Int, moving: CVPixelBuffer, reference: CVPixelBuffer) -> Bool {
        if dx == 0, dy == 0 { return true }
        let width = CVPixelBufferGetWidth(reference), height = CVPixelBufferGetHeight(reference)
        guard width == CVPixelBufferGetWidth(moving), height == CVPixelBufferGetHeight(moving),
              abs(dx) < width / 2, abs(dy) < height / 2 else { return false }

        CVPixelBufferLockBaseAddress(moving, .readOnly)
        CVPixelBufferLockBaseAddress(reference, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(reference, .readOnly)
            CVPixelBufferUnlockBaseAddress(moving, .readOnly)
        }
        guard let movingBase = CVPixelBufferGetBaseAddress(moving)?.assumingMemoryBound(to: UInt8.self),
              let referenceBase = CVPixelBufferGetBaseAddress(reference)?.assumingMemoryBound(to: UInt8.self)
        else { return false }
        let movingRow = CVPixelBufferGetBytesPerRow(moving)
        let referenceRow = CVPixelBufferGetBytesPerRow(reference)

        // compare green over the area both versions cover. dy is y-up, rows go down.
        var shifted = 0, unshifted = 0
        for y in stride(from: max(0, -dy), to: min(height, height - dy), by: 4) {
            for x in stride(from: max(0, dx), to: min(width, width + dx), by: 4) {
                let target = Int(referenceBase[y * referenceRow + x * 4 + 1])
                shifted += abs(target - Int(movingBase[(y + dy) * movingRow + (x - dx) * 4 + 1]))
                unshifted += abs(target - Int(movingBase[y * movingRow + x * 4 + 1]))
            }
        }
        return shifted < unshifted
    }

    /// applies a frame's transform to a buffer
    func apply(_ transform: FrameTransform, to buffer: CVPixelBuffer, using context: CIContext) -> CVPixelBuffer {
        guard case let .translation(dx, dy, measuredWidth) = transform else { return buffer }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let scale = measuredWidth > 0 ? CGFloat(width) / measuredWidth : 1
        let offset = CGAffineTransform(translationX: dx * scale, y: dy * scale)

        let source = CIImage(cvPixelBuffer: buffer)
        // extend the edges first: shifting by a fraction of a pixel would otherwise
        // leave see-through edge pixels, and those are what gets stretched inward
        let aligned = source
            .clampedToExtent()
            .transformed(by: offset)
            .cropped(to: source.extent)

        guard let output = CVPixelBuffer.bgra(width: width, height: height) else { return buffer }
        context.render(aligned, to: output, bounds: source.extent, colorSpace: CGColorSpaceCreateDeviceRGB())
        return output
    }
    func transformsOffActor(for frames: [CVPixelBuffer], reference: Int) async -> [FrameTransform] {
        let box = PixelBufferBox(buffers: frames)
        let pass = Task.detached(priority: .userInitiated) {
            self.transforms(for: box.buffers, reference: reference)
        }
        return await withTaskCancellationHandler { await pass.value } onCancel: { pass.cancel() }
    }
}
