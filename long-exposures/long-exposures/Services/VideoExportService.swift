//
//  VideoExportService.swift
//  long-exposures
//
//  Build-up (time-lapse) video export.
//

import Foundation
import AVFoundation
import CoreVideo
import CoreGraphics
import CoreImage

enum VideoExportError: LocalizedError {
    case writerSetupFailed
    case pixelBufferPoolUnavailable
    case pixelBufferCreationFailed
    case appendFailed
    case finalizeFailed(String)

    var errorDescription: String? {
        switch self {
        case .writerSetupFailed: return "Could not set up the video writer."
        case .pixelBufferPoolUnavailable: return "The video writer has no pixel buffer pool."
        case .pixelBufferCreationFailed: return "Could not create a video frame buffer."
        case .appendFailed: return "Failed to append a frame to the video."
        case .finalizeFailed(let m): return "Could not finish writing the video: \(m)."
        }
    }
}

/// Produces the growing composite for each video frame from a single pass over the clip.
actor BuildUpVideoRenderer {

    private let engine: BlendEngine
    private let feed: BlendFeed
    private let bias: Float
    private var accumulator: BlendAccumulator?
    private var lastComposite: CGImage?

    /// how many source frames are blended at each step of the video body.
    nonisolated let steps: [Int]

    init(engine: BlendEngine, feed: BlendFeed, frameCount: Int, bias: Float, maxBodyFrames: Int) {
        self.engine = engine
        self.feed = feed
        self.bias = bias
        let stride = max(1, Int((Double(frameCount) / Double(maxBodyFrames)).rounded(.up)))
        var steps = Array(Swift.stride(from: stride, through: frameCount, by: stride))
        if steps.last != frameCount { steps.append(frameCount) }
        self.steps = steps
    }

    /// composites must be asked for in order; past the last step the final one is held.
    func composite(at videoIndex: Int) async throws -> CGImage {
        let target = steps[min(videoIndex, steps.count - 1)]
        if let accumulator, accumulator.frameCount >= target, let lastComposite { return lastComposite }

        while (accumulator?.frameCount ?? 0) < target {
            guard let next = try await engine.advance(accumulator, with: feed) else { break }
            accumulator = next
        }
        guard let accumulator else { throw BlendError.noFrames }
        let image = try await engine.resolve(accumulator, bias: bias)
        lastComposite = image
        return image
    }
}

struct VideoExportService {
    func encode(totalFrames: Int, fps: Int,
                frameProvider: @escaping @Sendable (Int) async throws -> CGImage,
                onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("buildup-\(UUID().uuidString).mov")

        return try await Task.detached(priority: .userInitiated) {
            let first = try await frameProvider(0)
            // h264 needs even dimensions
            let width = max(2, first.width & ~1)
            let height = max(2, first.height & ~1)

            guard let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mov) else {
                throw VideoExportError.writerSetupFailed
            }

            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: Int(Double(width * height) * Double(fps) * 6),
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoMaxKeyFrameIntervalKey: fps
                ],

                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
                ]
            ]

            let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: width,
                    kCVPixelBufferHeightKey as String: height,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                ])


            guard writer.canAdd(input) else { throw VideoExportError.writerSetupFailed }
            writer.add(input)
            guard writer.startWriting() else {
                throw VideoExportError.finalizeFailed(writer.error?.localizedDescription ?? "unknown")
            }

            writer.startSession(atSourceTime: .zero)

            guard let pool = adaptor.pixelBufferPool else {
                writer.cancelWriting()
                throw VideoExportError.pixelBufferPoolUnavailable
            }

            for i in 0..<totalFrames {
                let image = i == 0 ? first : try await frameProvider(i)
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(for: .milliseconds(5))
                }
                let buffer = try Self.pixelBuffer(from: image, pool: pool,
                                                  width: width, height: height)
                                                  
                let time = CMTime(value: Int64(i), timescale: Int32(fps))

                guard adaptor.append(buffer, withPresentationTime: time) else {
                    writer.cancelWriting()
                    throw VideoExportError.appendFailed
                }
                onProgress?(Double(i + 1) / Double(totalFrames))
            }

            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else {
                throw VideoExportError.finalizeFailed(writer.error?.localizedDescription ?? "unknown")
            }

            return outputURL
        }.value
    }
    private nonisolated static func pixelBuffer(from image: CGImage, pool: CVPixelBufferPool,
                                                width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
              let pixelBuffer = buffer else {
            throw VideoExportError.pixelBufferCreationFailed
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: base,
                width: width, height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue) else {
            throw VideoExportError.pixelBufferCreationFailed

        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixelBuffer
    }
}
