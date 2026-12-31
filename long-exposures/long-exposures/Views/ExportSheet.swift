//
//  ExportSheet.swift
//  long-exposures
//
//  Save, share, or turn the current edit into a build-up video.
//

import SwiftUI

struct ExportSheet: View {

    @Bindable var model: EditorViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("Photo") {
                    Picker("Size", selection: $model.exportResolution) {
                        Text("Full size").tag(ExportResolution.full)
                        Text("Smaller file").tag(ExportResolution.standard)
                    }
                    .pickerStyle(.segmented)

                    Button("Save to Photos") { Task { await model.export(saveToPhotos: true) } }
                        .buttonStyle(PrimaryButtonStyle())
                    HStack(spacing: 10) {
                        Button(model.savedImageURL == nil ? "Save in Lapse" : "Saved") {
                            Task { await model.export(saveToPhotos: false) }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(model.savedImageURL != nil)
                        if let url = model.savedImageURL {
                            ShareLink(item: url) { Text("Share") }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }

                section("Build-up video") {
                    Text("A 5-second clip of the exposure building up frame by frame.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkMuted)
                    if let url = model.videoURL {
                        HStack(spacing: 10) {
                            Button("Save video") { Task { await model.saveVideoToPhotos() } }
                                .buttonStyle(SecondaryButtonStyle())
                            ShareLink(item: url) { Text("Share video") }
                                .buttonStyle(SecondaryButtonStyle())
                        }
                    } else {
                        Button("Make video") { Task { await model.exportVideo() } }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    if model.isExporting { ProgressView(value: model.exportProgress) }
                    if let message = model.exportMessage {
                        Text(message).font(.subheadline).foregroundStyle(Theme.ink)
                    }
                }
                .frame(minHeight: 44, alignment: .top)
            }
            .disabled(model.isExporting)
            .padding(20)
            .padding(.top, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.base)
        .presentationDetents([.height(500), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.isExporting)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.weight(.semibold))
            content()
        }
    }
}
