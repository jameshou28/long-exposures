//
//  NormalizationService.swift
//  long-exposures
//
//  Removes brightness and white-balance flicker across frames.
//

import Foundation
import CoreImage
import CoreVideo
import simd

/// per-channel linear-light gain applied to a frame to match the reference.
nonisolated struct FrameGain: Sendable {
    let rgb: SIMD3<Float>
    var isUnit: Bool { rgb == SIMD3<Float>(1, 1, 1) }
}

nonisolated struct NormalizationService: Sendable {
    /// gains larger/smaller than this are clamped
    private static let gainRange: ClosedRange<Float> = 0.5...2.0
    private static let minMean: Float = 0.004

    /// mean linear rgb of every frame. Measured once per clip.
    func means(for frames: [CVPixelBuffer], using context: CIContext) async -> [SIMD3<Float>] {
        let box = PixelBufferBox(buffers: frames)
        return await Task.detached(priority: .userInitiated) {
            box.buffers.map { frame in autoreleasepool { meanLinearRGB(of: frame, using: context) } }
        }.value
    }

    func gain(from mean: SIMD3<Float>, to reference: SIMD3<Float>) -> FrameGain {
        func channelGain(_ m: Float, _ r: Float) -> Float {
            guard m > Self.minMean else { return 1 }
            return min(max(r / m, Self.gainRange.lowerBound), Self.gainRange.upperBound)
        }
        return FrameGain(rgb: SIMD3<Float>(
            channelGain(mean.x, reference.x),
            channelGain(mean.y, reference.y),
            channelGain(mean.z, reference.z)
        ))
    }

    // Core Image's working space is already linear, so neither step below needs a tone curve.
    private func meanLinearRGB(of buffer: CVPixelBuffer, using context: CIContext) -> SIMD3<Float> {
        let image = CIImage(cvPixelBuffer: buffer)
        let averaged = image.applyingFilter("CIAreaAverage", parameters: [
            kCIInputExtentKey: CIVector(cgRect: image.extent)
        ])
        var pixel = [Float](repeating: 0, count: 4)
        context.render(averaged,
                       toBitmap: &pixel,
                       rowBytes: 16,
                       bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf,
                       colorSpace: nil)
        return SIMD3<Float>(pixel[0], pixel[1], pixel[2])
    }

    /// applies a linear-light gain to a frame, returning a same-size BGRA buffer
    func apply(_ gain: FrameGain, to buffer: CVPixelBuffer, using context: CIContext) -> CVPixelBuffer {
        guard !gain.isUnit,
              let output = CVPixelBuffer.bgra(width: CVPixelBufferGetWidth(buffer),
                                              height: CVPixelBufferGetHeight(buffer))
        else { return buffer }

        let source = CIImage(cvPixelBuffer: buffer)
        let normalized = source
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: CGFloat(gain.rgb.x), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: CGFloat(gain.rgb.y), z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(gain.rgb.z), w: 0)
            ])
            .cropped(to: source.extent)
        context.render(normalized, to: output, bounds: source.extent,
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return output
    }
}
