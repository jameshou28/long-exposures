//
//  ContentView.swift
//  long-exposures
//
//  import a Live Photo or video, then drive the interactive editor.
//

import SwiftUI
import AVFoundation

struct ContentView: View {

    @State private var frameStore = FrameStore()
    @State private var library = LibraryStore()
    @State private var settings = AppSettings()
    @State private var editorModel: EditorViewModel?
    @State private var isPickerPresented = false
    @State private var isLibraryPresented = false
    @State private var isCapturePresented = false
    @State private var isSettingsPresented = false
    @State private var isOnboardingPresented = false
    @State private var primingFor: PermissionPriming.Kind?
    @State private var statusMessage = Self.idleMessage
    @State private var pendingClip: PendingClip?
    @State private var importTask: Task<Void, Never>?
    @State private var importProgress: Double?
    private var isWorking: Bool { importTask != nil }

    private let importService = ImportService()

    var body: some View {
        NavigationStack {
            Group {
                if let editorModel {
                    EditorView(model: editorModel)
                } else if let pendingClip {
                    TrimView(clip: pendingClip) {
                        ImportService.removeTempFile(pendingClip.url)
                        self.pendingClip = nil
                    } onUse: { seconds in
                        self.pendingClip = nil
                        decode(pendingClip.url, seconds: seconds)
                    }
                } else {
                    landing
                }
            }
            .navigationTitle("Lapse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        isLibraryPresented = true
                    } label: {
                        Image(systemName: "photo.stack")
                    }
                    .accessibilityLabel("Library")
                }
                if editorModel == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isSettingsPresented = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .accessibilityLabel("Settings")
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New") { returnToLanding() }
                            .disabled(isWorking)
                    }
                }
            }
        }
        .sheet(isPresented: $isPickerPresented) {
            LivePhotoPicker { provider in
                isPickerPresented = false
                guard let provider else { return }
                load { try await LivePhotoPicker.loadClip(from: provider) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $isLibraryPresented) {
            NavigationStack {
                LibraryView(library: library)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { isLibraryPresented = false }
                        }
                    }
            }
        }
        .fullScreenCover(isPresented: $isCapturePresented) {
            CaptureView { url in
                guard let url else {
                    statusMessage = "Nothing was recorded. Try holding on for a moment longer."
                    return
                }
                load { url }
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            NavigationStack {
                SettingsView(settings: settings) {
                    isSettingsPresented = false
                    isOnboardingPresented = true
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { isSettingsPresented = false }
                    }
                }
            }
        }
        .sheet(item: $primingFor) { kind in
            PermissionPriming(kind: kind) {
                primingFor = nil
                Task { await requestAndCapture() }
            } onCancel: {
                primingFor = nil
            }
        }
        .fullScreenCover(isPresented: $isOnboardingPresented) {
            OnboardingView {
                settings.hasSeenOnboarding = true
                isOnboardingPresented = false
            }
        }
        .onAppear {
            if !settings.hasSeenOnboarding {
                isOnboardingPresented = true
            }
        }
    }

    private var landing: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "camera.aperture")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text(statusMessage)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            if isWorking {
                if let importProgress {
                    ProgressView(value: importProgress).padding(.horizontal, 40)
                } else {
                    ProgressView()
                }
                Button("Cancel") { importTask?.cancel() }
            }
            VStack(spacing: 12) {
                Button {
                    isPickerPresented = true
                } label: {
                    Text("Pick Live Photo or Video")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(.tint, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                }
                Button {
                    Task { await beginCapture() }
                } label: {
                    Label("Capture", systemImage: "camera")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .disabled(isWorking)
            .padding(.horizontal, 40)
            Spacer()
        }
        .padding()
    }

    private static let idleMessage = "Pick a Live Photo or video, or capture one to begin."

    private func returnToLanding() {
        editorModel?.close()
        editorModel = nil
        frameStore.clear()
        statusMessage = Self.idleMessage
    }

    private func beginCapture() async {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            primingFor = .camera
            return
        }
        await requestAndCapture()
    }

    private func requestAndCapture() async {
        let status = await CaptureService.requestAuthorization()
        guard status == .authorized else {
            statusMessage = "Camera access denied. Enable it in Settings."
            return
        }
        isCapturePresented = true
    }

    // MARK: import

    /// gets a clip onto disk, then trims or decodes it.
    private func load(_ fetch: @escaping () async throws -> URL) {
        runImport("Loading clip…") {
            let url = try await fetch()
            do {
                try Task.checkCancellation()
                let info = try await importService.info(for: url)
                if info.needsTrim {
                    pendingClip = PendingClip(url: url, info: info)
                } else {
                    try await openEditor(url, seconds: nil)
                }
            } catch {
                ImportService.removeTempFile(url)
                throw error
            }
        }
    }

    private func decode(_ url: URL, seconds: ClosedRange<Double>) {
        runImport("Reading frames…") {
            do {
                try await openEditor(url, seconds: seconds)
            } catch {
                ImportService.removeTempFile(url)
                throw error
            }
        }
    }

    private func openEditor(_ url: URL, seconds: ClosedRange<Double>?) async throws {
        statusMessage = "Reading frames…"
        let clip = try await importService.importClip(from: url, seconds: seconds) { fraction in
            Task { @MainActor in if importTask != nil { importProgress = fraction } }
        }
        let engine = try BlendEngine()
        frameStore.ingest(clip)
        editorModel = EditorViewModel(frameStore: frameStore, engine: engine,
                                      library: library, settings: settings)
    }

    private func runImport(_ message: String, _ work: @escaping () async throws -> Void) {
        guard importTask == nil else { return }
        statusMessage = message
        importTask = Task {
            do {
                try await work()
                statusMessage = Self.idleMessage
            } catch is CancellationError {
                statusMessage = Self.idleMessage
            } catch {
                statusMessage = error.localizedDescription
            }
            importTask = nil
            importProgress = nil
        }
    }
}

#Preview {
    ContentView()
}
