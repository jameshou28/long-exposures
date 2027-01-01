//
//  CaptureView.swift
//  long-exposures
//
//  The in-app capture screen. Live preview with a record button; locks
//  exposure and white balance on record so frames stay consistent. On stop, the
//  recorded clip is handed back and imported like any other.
//

import SwiftUI

struct CaptureView: View {

    /// Called with the recorded clip, or nil if nothing usable was recorded.
    let onCaptured: (URL?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var capture = CaptureService()
    @State private var isCancelled = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if capture.isConfigured {
                CapturePreview(session: capture.session)
                    .ignoresSafeArea()
            }

            VStack {
                topBar
                Spacer()
                if let error = capture.errorMessage {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding()
                        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                        .padding()
                }
                controls
            }
        }
        .task { await capture.configure() }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true } // or the phone locks mid-recording
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            capture.stopSession()
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                isCancelled = true
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            }
            .accessibilityLabel("Cancel capture")
            Spacer()
            if capture.state == .recording, let startedAt = capture.startedAt {
                Label {
                    Text(timerInterval: startedAt...startedAt.addingTimeInterval(CaptureService.maxSeconds),
                         countsDown: false)
                } icon: {
                    Image(systemName: "record.circle")
                }
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.red.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding()
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if capture.state == .idle, capture.isConfigured {
                Text("Hold steady. Exposure locks when you start.")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            }
            recordButton
                .padding(.bottom, 32)
        }
    }

    private var recordButton: some View {
        Button {
            switch capture.state {
            case .idle:
                Task {
                    let clip = await capture.record()
                    if isCancelled {
                        if let clip { ImportService.removeTempFile(clip) }
                    } else {
                        onCaptured(clip)
                        dismiss()
                    }
                }
            case .recording:
                capture.stopRecording()
            case .finished:
                break
            }
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white, lineWidth: 4)
                    .frame(width: 76, height: 76)
                RoundedRectangle(cornerRadius: capture.state == .recording ? 6 : 30)
                    .fill(.red)
                    .frame(width: capture.state == .recording ? 32 : 60,
                           height: capture.state == .recording ? 32 : 60)
                    .animation(.easeInOut(duration: 0.2), value: capture.state)
            }
        }
        .disabled(!capture.isConfigured || capture.state == .finished)
        .opacity(capture.isConfigured ? 1 : 0.3)
        .accessibilityLabel(capture.state == .recording ? "Stop recording" : "Start recording")
    }
}
