//
//  LibraryView.swift
//  long-exposures
//
//  The grid of saved exposures on the home screen, and the full-screen view of one.
//

import SwiftUI

struct LibraryGrid: View {

    let library: LibraryStore
    let onEdit: (Exposure) -> Void
    @State private var selected: Exposure?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(library.exposures) { exposure in
                    Button { selected = exposure } label: { LibraryCell(url: library.imageURL(for: exposure)) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(exposure.mode.capitalized), \(exposure.frameCount) frames, "
                                            + exposure.createdAt.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .fullScreenCover(item: $selected) { ExposureDetailView(library: library, exposure: $0, onEdit: onEdit) }
    }
}

private struct LibraryCell: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Theme.panel
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: url) { image = await LibraryStore.thumbnail(at: url) }
    }
}

struct ExposureDetailView: View {

    let library: LibraryStore
    let exposure: Exposure
    let onEdit: (Exposure) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var saveMessage: String?
    @State private var isSaving = false
    @State private var isConfirmingDelete = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                IconButton(systemName: "xmark", label: "Close") { dismiss() }
                Spacer()
                IconButton(systemName: "trash", label: "Delete") { isConfirmingDelete = true }
            }
            .padding(.horizontal, 8)

            ZStack {
                Color.black
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel("Saved exposure")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 14) {
                HStack {
                    Text(exposure.mode.capitalized)
                    Spacer()
                    Text("\(exposure.frameCount) frames").foregroundStyle(Theme.inkMuted)
                    Text(exposure.createdAt, format: .dateTime.day().month().year()).foregroundStyle(Theme.inkMuted)
                }
                .font(.footnote.monospacedDigit())

                if library.clipURL(for: exposure) != nil {
                    Button("Edit") {
                        dismiss()
                        onEdit(exposure)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                HStack(spacing: 10) {
                    Button("Save to Photos") { Task { await saveToPhotos() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(isSaving || image == nil)
                    ShareLink(item: library.imageURL(for: exposure)) { Text("Share") }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if let saveMessage {
                    Text(saveMessage).font(.footnote).foregroundStyle(Theme.inkMuted)
                }
            }
            .padding(20)
        }
        .background(Theme.base)
        .task { image = library.image(for: exposure) }
        .confirmationDialog("Delete this exposure?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                library.delete(exposure)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It's removed from Lapse. Copies in Photos stay.")
        }
    }

    private func saveToPhotos() async {
        guard let cgImage = image?.cgImage else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await ExportService.saveToPhotos(cgImage)
            saveMessage = "Saved to Photos."
        } catch {
            saveMessage = "Couldn't save. \(error.localizedDescription)"
        }
    }
}
