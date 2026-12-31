//
//  SettingsView.swift
//  long-exposures
//
//  App defaults — the blend mode and export resolution a new edit starts
//  with. Changes persist immediately via AppSettings.
//

import SwiftUI

struct SettingsView: View {

    @Bindable var settings: AppSettings
    /// Re-opens the first-launch intro.
    var onShowOnboarding: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    var body: some View {
        NavigationStack {
            form
                .scrollContentBackground(.hidden)
                .background(Theme.base)
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                }
        }
    }

    private var form: some View {
        Form {
            Section {
                Picker("Blend", selection: $settings.defaultMode) {
                    ForEach(BlendMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Picker("Export resolution", selection: $settings.defaultResolution) {
                    ForEach(ExportResolution.allCases, id: \.self) { resolution in
                        Text(resolution.displayName).tag(resolution)
                    }
                }
            } header: {
                Text("Defaults")
            } footer: {
                Text("New edits open with these. You can still change them per edit.")
            }

            Section {
                Button {
                    onShowOnboarding()
                } label: {
                    Label("How it works", systemImage: "questionmark.circle")
                }
            }

            Section("About") {
                LabeledContent("Version", value: version)
                LabeledContent("Processing", value: "On device")
                LabeledContent("Data collected", value: "None")
                LabeledContent("Made by", value: "James Hou")
                if let repo = URL(string: "https://github.com/jameshou28/long-exposures") {
                    Link(destination: repo) {
                        Label("Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
                if let privacy = URL(string: "https://long-exposures.jameshou28.com/privacy.html") {
                    Link(destination: privacy) {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }
                }
            }
        }
    }
}
