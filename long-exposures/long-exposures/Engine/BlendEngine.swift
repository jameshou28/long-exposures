//
//  BlendEngine.swift
//  long-exposures
//
//  The core blend engine. Frames are pulled one at a time and folded into
//  running min/max/sum textures, so memory doesn't grow with the frame count.
//

import Foundation
import Metal
import CoreVideo
import CoreImage

enum BlendMode: String, CaseIterable {
    case average
    case lighten
    case darken

    var bias: Float {
        switch self {
        case .average: return 0
        case .lighten: return 1
        case .darken:  return -1
        }
    }
}

/// Everything the engine needs to smooth motion for a blend.
nonisolated struct BlendInterpolation: Sendable {
    let flows: [FlowField?]
    let shakeDeltas: [SIMD2<Float>]

    ///Hard cap on synthesized samples per gap to prevent stalling
    static let maxSamplesPerGap = 15
    static let targetStepPixels: Float = 8

    func sliced(to range: ClosedRange<Int>) -> BlendInterpolation {
        guard range.lowerBound < range.upperBound,
              range.lowerBound >= 0, range.upperBound <= flows.count else {
            return BlendInterpolation(flows: [], shakeDeltas: [])
        }
        let gaps = range.lowerBound..<range.upperBound
        return BlendInterpolation(
            flows: Array(flows[gaps]),
            shakeDeltas: shakeDeltas.isEmpty ? [] : Array(shakeDeltas[gaps]))
    }
}

enum BlendError: LocalizedError {
    case metalUnavailable
    case libraryLoadFailed
    case kernelNotFound(String)
    case textureAllocationFailed
    case noFrames
    case commandEncodingFailed
    case imageReadbackFailed

    var errorDescription: String? {
        switch self {
        case .metalUnavailable: return "No Metal device available."
        case .libraryLoadFailed: return "Could not load the Metal shader library."
        case .kernelNotFound(let n): return "Compute kernel '\(n)' not found."
        case .textureAllocationFailed: return "Not enough memory to blend this clip."
        case .noFrames: return "No frames to blend."
        case .commandEncodingFailed: return "The blend was interrupted. Try again."
        case .imageReadbackFailed: return "Failed to read the blended image back from the GPU."
        }
    }
}

/// Running totals for a blend in progress.
nonisolated final class BlendAccumulator: @unchecked Sendable {
    let width: Int
    let height: Int
    let minTex: MTLTexture
    let maxTex: MTLTexture
    let sumTex: MTLTexture

    fileprivate(set) var frameCount = 0
    /// at most this many frames queued on the GPU, which bounds memory
    fileprivate let inFlight = DispatchSemaphore(value: 3)
    private let lock = NSLock()
    private var failed = false

    fileprivate init(width: Int, height: Int,
                     minTex: MTLTexture, maxTex: MTLTexture, sumTex: MTLTexture) {
        self.width = width
        self.height = height
        self.minTex = minTex
        self.maxTex = maxTex
        self.sumTex = sumTex
    }

    fileprivate func finishFrame(error: Error?) {
        if error != nil { lock.withLock { failed = true } }
        inFlight.signal()
    }
    fileprivate var hasFailed: Bool { lock.withLock { failed } }
}

/// Pulls frames from a stream into an accumulator, looking one frame ahead so
/// motion between neighbours can be smoothed.
nonisolated final class BlendFeed: @unchecked Sendable {
    private let stream: FrameStream
    private let interpolation: BlendInterpolation?
    private var current: CVPixelBuffer?
    private var started = false
    private var index = 0

    init(stream: FrameStream, interpolation: BlendInterpolation?) {
        self.stream = stream
        self.interpolation = interpolation
    }

    struct Step {
        let frame: CVPixelBuffer
        let next: CVPixelBuffer?
        let flow: FlowField?
        let shakeDelta: SIMD2<Float>
    }

    func nextStep() throws -> Step? {
        if !started {
            current = try stream.next()
            started = true
        }
        guard let frame = current else { return nil }
        let next = try stream.next()
        defer { current = next; index += 1 }
        let flow = interpolation.flatMap { index < $0.flows.count ? $0.flows[index] : nil }
        let shake = interpolation.flatMap { index < $0.shakeDeltas.count ? $0.shakeDeltas[index] : nil }
        return Step(frame: frame, next: next, flow: flow, shakeDelta: shake ?? .zero)
    }
}

/// An actor so GPU waits never block the main thread.
actor BlendEngine {

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let textureCache: CVMetalTextureCache
    private let ciContext: CIContext

    private let clearPipeline: MTLComputePipelineState
    private let accumulatePipeline: MTLComputePipelineState
    private let interpolatePipeline: MTLComputePipelineState
    private let resolvePipeline: MTLComputePipelineState

    private struct WarpParams {
        var t: Float
        var flowScale: Float
        var shakeDelta: SIMD2<Float>
    }

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { throw BlendError.metalUnavailable }
        guard let library = device.makeDefaultLibrary() else { throw BlendError.libraryLoadFailed }

        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        guard let textureCache = cache else { throw BlendError.textureAllocationFailed }

        func pipeline(_ name: String) throws -> MTLComputePipelineState {
            guard let function = library.makeFunction(name: name) else {
                throw BlendError.kernelNotFound(name)
            }
            return try device.makeComputePipelineState(function: function)
        }

        self.device = device
        self.commandQueue = queue
        self.textureCache = textureCache
        self.ciContext = CIContext(mtlDevice: device)
        self.clearPipeline = try pipeline("clearAccumulators")
        self.accumulatePipeline = try pipeline("accumulate")
        self.interpolatePipeline = try pipeline("accumulateInterpolated")
        self.resolvePipeline = try pipeline("resolve")
    }

    // MARK: blending

    /// folds a whole stream. `resolve` the result with any bias, as often as needed.
    func accumulate(_ feed: BlendFeed,
                    onFrame: (@Sendable (Int) -> Void)? = nil) throws -> BlendAccumulator {
        guard let first = try feed.nextStep() else { throw BlendError.noFrames }
        let acc = try makeAccumulator(width: CVPixelBufferGetWidth(first.frame),
                                      height: CVPixelBufferGetHeight(first.frame))
        try add(first, to: acc)
        onFrame?(acc.frameCount)
        while let step = try feed.nextStep() {
            try Task.checkCancellation()
            try add(step, to: acc)
            onFrame?(acc.frameCount)
        }
        return acc
    }

    /// folds one more frame into `acc`, creating it on the first call.
    /// Returns nil when the feed is exhausted.
    func advance(_ acc: BlendAccumulator?, with feed: BlendFeed) throws -> BlendAccumulator? {
        guard let step = try feed.nextStep() else { return nil }
        let acc = try acc ?? makeAccumulator(width: CVPixelBufferGetWidth(step.frame),
                                             height: CVPixelBufferGetHeight(step.frame))
        try add(step, to: acc)
        return acc
    }

    func resolve(_ acc: BlendAccumulator, bias: Float) throws -> CGImage {
        guard acc.frameCount > 0 else { throw BlendError.noFrames }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: acc.width, height: acc.height, mipmapped: false)
        descriptor.usage = [.shaderWrite, .shaderRead]
        descriptor.storageMode = .shared
        guard let output = device.makeTexture(descriptor: descriptor) else {
            throw BlendError.textureAllocationFailed
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw BlendError.commandEncodingFailed
        }
        encoder.setComputePipelineState(resolvePipeline)
        encoder.setTextures([acc.minTex, acc.maxTex, acc.sumTex, output], range: 0..<4)
        var bias = min(max(bias, -1), 1)
        encoder.setBytes(&bias, length: MemoryLayout<Float>.size, index: 0)
        dispatch(encoder, pipeline: resolvePipeline, width: acc.width, height: acc.height)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted() // earlier frames share the queue, so they're done too
        guard commandBuffer.error == nil, !acc.hasFailed else { throw BlendError.commandEncodingFailed }
        return try cgImage(from: output)
    }

    // MARK: gpu work

    private func makeAccumulator(width: Int, height: Int) throws -> BlendAccumulator {
        func texture(_ format: MTLPixelFormat) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw BlendError.textureAllocationFailed
            }
            return texture
        }
        // half floats are plenty for min/max; only the running sum needs 32 bits
        let acc = BlendAccumulator(width: width, height: height,
                                   minTex: try texture(.rgba16Float),
                                   maxTex: try texture(.rgba16Float),
                                   sumTex: try texture(.rgba32Float))
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw BlendError.commandEncodingFailed
        }
        encoder.setComputePipelineState(clearPipeline)
        encoder.setTextures([acc.minTex, acc.maxTex, acc.sumTex], range: 0..<3)
        dispatch(encoder, pipeline: clearPipeline, width: width, height: height)
        encoder.endEncoding()
        commandBuffer.commit()
        return acc
    }

    /// one GPU job per frame: small enough that iOS never aborts it for running long.
    private func add(_ step: BlendFeed.Step, to acc: BlendAccumulator) throws {
        guard let frame = texture(from: step.frame, format: .bgra8Unorm) else {
            throw BlendError.textureAllocationFailed
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw BlendError.commandEncodingFailed
        }
        // CVMetalTextures must outlive the GPU work that reads them
        var retained: [AnyObject] = [frame.owner, step.frame]

        encoder.setComputePipelineState(accumulatePipeline)
        encoder.setTextures([frame.texture, acc.minTex, acc.maxTex, acc.sumTex], range: 0..<4)
        dispatch(encoder, pipeline: accumulatePipeline, width: acc.width, height: acc.height)

        if let next = step.next, let flow = step.flow,
           let nextTexture = texture(from: next, format: .bgra8Unorm),
           let flowTexture = texture(from: flow.buffer, format: .rg16Float) {
            retained += [nextTexture.owner, flowTexture.owner, next, flow.buffer]
            let flowScale = Float(acc.width) / Float(flow.measuredWidth)
            let samples = Self.sampleCount(for: flow, flowScale: flowScale)

            encoder.setComputePipelineState(interpolatePipeline)
            encoder.setTextures([frame.texture, nextTexture.texture, flowTexture.texture,
                                 acc.minTex, acc.maxTex, acc.sumTex], range: 0..<6)
            for k in 1...samples {
                encoder.memoryBarrier(scope: .textures)
                var params = WarpParams(t: Float(k) / Float(samples + 1),
                                        flowScale: flowScale, shakeDelta: step.shakeDelta)
                encoder.setBytes(&params, length: MemoryLayout<WarpParams>.stride, index: 0)
                dispatch(encoder, pipeline: interpolatePipeline, width: acc.width, height: acc.height)
            }
        }
        encoder.endEncoding()

        acc.inFlight.wait()
        commandBuffer.addCompletedHandler { [retained] buffer in
            withExtendedLifetime(retained) { acc.finishFrame(error: buffer.error) }
        }
        commandBuffer.commit()
        acc.frameCount += 1
        // otherwise the cache holds on to about a second of finished frames: 500 MB at 4K
        CVMetalTextureCacheFlush(textureCache, 0)
    }

    private static func sampleCount(for flow: FlowField, flowScale: Float) -> Int {
        guard flow.maxMagnitude.isFinite, flowScale.isFinite, flowScale > 0 else { return 1 }
        let magnitude = flow.maxMagnitude * flowScale
        let ideal = Int((magnitude / BlendInterpolation.targetStepPixels).rounded(.up)) - 1
        return min(BlendInterpolation.maxSamplesPerGap, max(1, ideal))
    }

    private func dispatch(_ encoder: MTLComputeCommandEncoder, pipeline: MTLComputePipelineState,
                          width: Int, height: Int) {
        let w = pipeline.threadExecutionWidth
        let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        encoder.dispatchThreadgroups(
            MTLSize(width: (width + w - 1) / w, height: (height + h - 1) / h, depth: 1),
            threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
    }

    private func texture(from buffer: CVPixelBuffer,
                         format: MTLPixelFormat) -> (texture: MTLTexture, owner: CVMetalTexture)? {
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, textureCache, buffer, nil, format,
            CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0, &cvTexture)
        guard status == kCVReturnSuccess, let cvTexture,
              let texture = CVMetalTextureGetTexture(cvTexture) else { return nil }
        return (texture, cvTexture)
    }

    private func cgImage(from texture: MTLTexture) throws -> CGImage {
        guard let ciImage = CIImage(mtlTexture: texture, options: [
            .colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
        ]) else { throw BlendError.imageReadbackFailed }
        let flipped = ciImage.transformed(by: CGAffineTransform(scaleX: 1, y: -1)
            .translatedBy(x: 0, y: -ciImage.extent.height))
        guard let cg = ciContext.createCGImage(flipped, from: flipped.extent) else {
            throw BlendError.imageReadbackFailed
        }
        return cg
    }
}
