//
//  ContentView.swift
//  long-exposures
//
//  The home screen (saved exposures, import, camera) and the import flow:
//  pick or record a clip, trim it if it's long, then edit.
//

import SwiftUI
import AVFoundation

struct ContentView: View {

    @State private var library = LibraryStore()
    @State private var settings = AppSettings()

    @State private var editorModel: EditorViewModel?
    @State private var pendingClip: PendingClip?
    @State private var importTask: Task<Void, Never>?
    /// goes up when an import starts or is cancelled, so an abandoned one can't touch the screen
    @State private var importRun = 0
    @State private var importProgress: Double?
    @State private var importStatus = ""
    @State private var notice: Notice?

    @State private var isPickerPresented = false
    @State private var isCapturePresented = false
    @State private var isSettingsPresented = false
    @State private var isOnboardingPresented = false
    @State private var isCameraPrimingPresented = false

    private let importService = ImportService()

    private struct Notice {
        let text: String
        var opensSettings = false
    }

    var body: some View {
        Group {
            if let editorModel {
                EditorView(model: editorModel, onClose: closeEditor)
            } else if let pendingClip {
                TrimView(clip: pendingClip) {
                    ImportService.removeTempFile(pendingClip.url)
                    self.pendingClip = nil
                } onUse: { seconds in
                    self.pendingClip = nil
                    decode(pendingClip.url, seconds: seconds)
                }
            } else {
                home
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.base)
        .sheet(isPresented: $isPickerPresented) {
            LivePhotoPicker { provider in
                isPickerPresented = false
                guard let provider else { return }
                load { try await LivePhotoPicker.loadClip(from: provider) }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $isCapturePresented) {
            CaptureView { url in
                guard let url else {
                    notice = Notice(text: "Nothing was recorded. Try recording for a moment longer.")
                    return
                }
                load { url }
            }
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsView(settings: settings, library: library) {
                isSettingsPresented = false
                isOnboardingPresented = true
            }
        }
        .sheet(isPresented: $isCameraPrimingPresented) {
            CameraPriming {
                isCameraPrimingPresented = false
                Task { await openCamera() }
            } onCancel: {
                isCameraPrimingPresented = false
            }
        }
        .fullScreenCover(isPresented: $isOnboardingPresented) {
            OnboardingView {
                settings.hasSeenOnboarding = true
                isOnboardingPresented = false
            }
        }
        .onAppear {
            if !settings.hasSeenOnboarding { isOnboardingPresented = true }
        }
    }

    // MARK: home

    private var home: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Lapse")
                    .font(.largeTitle.weight(.bold).width(.expanded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton(systemName: "gearshape", label: "Settings") { isSettingsPresented = true }
            }
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .padding(.bottom, 8)

            if library.exposures.isEmpty { emptyLibrary } else { LibraryGrid(library: library, onEdit: reopen) }
            actionBar
        }
    }

    private var emptyLibrary: some View {
        VStack(alignment: .leading, spacing: 16) {
            Color.clear
                .overlay { Image(.sampleNight).resizable().scaledToFill() }
                .clipped()
                .accessibilityElement()
                .accessibilityLabel("Sample exposure: a city street at night with car light trails")
            VStack(alignment: .leading, spacing: 6) {
                Text("Make your first exposure").font(.title2.weight(.semibold))
                Text("Start with a Live Photo or video. This one was made in Lapse, handheld.")
                    .font(.body)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 4)
    }

    private var actionBar: some View {
        VStack(spacing: 12) {
            if importTask != nil {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(importStatus).font(.subheadline)
                        ProgressView(value: importProgress ?? 0)
                            .opacity(importProgress == nil ? 0.4 : 1)
                    }
                    Button("Cancel", action: cancelImport)
                        .buttonStyle(SecondaryButtonStyle(fullWidth: false))
                }
                .frame(minHeight: 52)
            } else {
                if let notice {
                    HStack {
                        Text(notice.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                        if notice.opensSettings, let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("Settings", destination: url).font(.subheadline.weight(.semibold))
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button("Import a clip") {
                        notice = nil
                        isPickerPresented = true
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button {
                        notice = nil
                        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                            isCameraPrimingPresented = true
                        } else {
                            Task { await openCamera() }
                        }
                    } label: {
                        Image(systemName: "camera").accessibilityLabel("Camera")
                    }
                    .buttonStyle(SecondaryButtonStyle(fullWidth: false))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func openCamera() async {
        guard await CaptureService.requestAuthorization() == .authorized else {
            notice = Notice(text: "Lapse doesn't have camera access.", opensSettings: true)
            return
        }
        isCapturePresented = true
    }

    private func closeEditor() {
        editorModel?.close()
        editorModel = nil
    }

    // MARK: import

    /// gets a clip onto disk, then trims or decodes it.
    private func load(_ fetch: @escaping () async throws -> URL) {
        runImport("Loading clip…") {
            let url = try await fetch()
            do {
                try Task.checkCancellation()
                let info = try await importService.info(for: url)
                try Task.checkCancellation()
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
        importStatus = "Reading frames…"
        let engine = try BlendEngine()
        let clip = try await Foreground.run {
            try await importService.importClip(from: url, seconds: seconds, onProgress: progressHandler)
        }
        try Task.checkCancellation()
        editorModel = EditorViewModel(frameStore: FrameStore(clip), engine: engine,
                                      library: library, settings: settings)
    }

    /// opens a saved exposure with the frames and settings it was made with.
    private func reopen(_ exposure: Exposure) {
        guard let edit = exposure.edit, let url = library.clipURL(for: exposure) else { return }
        runImport("Opening…") {
            let engine = try BlendEngine()
            let clip = try await Foreground.run {
                try await importService.reopen(url, times: edit.times, onProgress: progressHandler)
            }
            try Task.checkCancellation()
            editorModel = EditorViewModel(frameStore: FrameStore(clip), engine: engine, library: library,
                                          settings: settings, editing: exposure)
        }
    }

    private var progressHandler: @Sendable (Double) -> Void {
        { fraction in Task { @MainActor in if importTask != nil { importProgress = fraction } } }
    }

    private func runImport(_ status: String, _ work: @escaping () async throws -> Void) {
        guard importTask == nil else { return }
        notice = nil
        importStatus = status
        importRun += 1
        let run = importRun
        importTask = Task {
            var failure: Error?
            do { try await work() } catch { failure = error }
            guard run == importRun else { return } // cancelled; the screen has moved on
            if let failure { notice = Notice(text: failure.localizedDescription) }
            importTask = nil
            importProgress = nil
        }
    }

    /// frees the screen right away; a download can take a while to notice it was cancelled.
    private func cancelImport() {
        importTask?.cancel()
        importRun += 1
        importTask = nil
        importProgress = nil
    }
}

#Preview {
    ContentView()
}
