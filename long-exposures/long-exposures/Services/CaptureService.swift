//
//  CaptureService.swift
//  long-exposures
//
//  In-app capture with locked exposure and white balance. Locked capture
//  produces consistent frames, which sidesteps the exposure-flicker problem
//  normalization solves for imported clips. Records to a file, so a long clip
//  costs disk rather than memory, and takes the same path as an import.
//

import Foundation
import AVFoundation

enum CaptureError: LocalizedError {
    case authorizationDenied
    case noCamera
    case configurationFailed

    var errorDescription: String? {
        switch self {
        case .authorizationDenied: return "Camera access was denied. Enable it in Settings."
        case .noCamera: return "No usable camera was found on this device."
        case .configurationFailed: return "Could not configure the camera session."
        }
    }
}

@Observable
@MainActor
final class CaptureService {

    enum State {
        case idle // configured, previewing, not recording
        case recording
        case finished
    }

    static let maxSeconds: Double = 60

    private(set) var state: State = .idle
    private(set) var isConfigured = false
    private(set) var startedAt: Date?
    var errorMessage: String?

    @ObservationIgnored private let controller = SessionController()

    /// what the preview layer renders. Exposed for CapturePreview.
    var session: AVCaptureSession { controller.session }

    static func requestAuthorization() async -> AVAuthorizationStatus {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            return granted ? .authorized : .denied
        }
        return status
    }

    /// builds the session and starts previewing.
    func configure() async {
        guard !isConfigured else { return }
        guard await Self.requestAuthorization() == .authorized else {
            errorMessage = CaptureError.authorizationDenied.errorDescription
            return
        }
        do {
            try await controller.configure()
            isConfigured = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stopSession() {
        controller.stopSession()
    }

    /// locks exposure + white balance and records until `stopRecording`, the time
    /// limit, or an interruption. Returns the clip, or nil if nothing usable was recorded.
    func record() async -> URL? {
        guard state == .idle, isConfigured else { return nil }
        state = .recording
        startedAt = .now
        let url = await controller.record(maxSeconds: Self.maxSeconds)
        state = .finished
        return url
    }

    func stopRecording() {
        controller.stopRecording()
    }
}

/// All session work is confined to `queue`.
private nonisolated final class SessionController: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.jameshou.longexposures.capture")
    private let output = AVCaptureMovieFileOutput()
    private var device: AVCaptureDevice?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var continuation: CheckedContinuation<URL?, Never>?
    /// recording takes a moment to begin; a stop that arrives before then waits for it
    private var stopRequested = false

    func configure() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    try buildSession()
                    session.startRunning()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func buildSession() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else { throw CaptureError.noCamera }
        guard let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input), session.canAddOutput(output) else {
            throw CaptureError.configurationFailed
        }
        session.addInput(input)
        session.addOutput(output)
        device = camera
        rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: nil)
    }

    func stopSession() {
        queue.async { [self] in
            requestStop()
            if session.isRunning { session.stopRunning() }
        }
    }

    func record(maxSeconds: Double) async -> URL? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard session.isRunning, let connection = output.connection(with: .video) else {
                    continuation.resume(returning: nil)
                    return
                }
                if let angle = rotation?.videoRotationAngleForHorizonLevelCapture,
                   connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
                self.continuation = continuation
                stopRequested = false
                lockExposureAndWhiteBalance()
                output.maxRecordedDuration = CMTime(seconds: maxSeconds, preferredTimescale: 600)
                output.startRecording(to: ImportService.newTempURL(), recordingDelegate: self)
            }
        }
    }

    func stopRecording() {
        queue.async { [self] in requestStop() }
    }

    private func requestStop() {
        stopRequested = true
        if output.isRecording { output.stopRecording() }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo url: URL,
                    from connections: [AVCaptureConnection]) {
        queue.async { [self] in if stopRequested { requestStop() } }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        // hitting the time limit reports an "error" with a perfectly good file
        let usable = error == nil
            || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        if !usable { ImportService.removeTempFile(url) }
        queue.async { [self] in
            continuation?.resume(returning: usable ? url : nil)
            continuation = nil
        }
    }

    /// Pins shutter/ISO and white balance so every captured frame matches.
    private func lockExposureAndWhiteBalance() {
        guard let device, (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if device.isExposureModeSupported(.custom) {
            device.setExposureModeCustom(duration: AVCaptureDevice.currentExposureDuration,
                                         iso: AVCaptureDevice.currentISO, completionHandler: nil)
        } else if device.isExposureModeSupported(.locked) {
            device.exposureMode = .locked
        }
        if device.isWhiteBalanceModeSupported(.locked) {
            device.whiteBalanceMode = .locked
        }
    }
}
