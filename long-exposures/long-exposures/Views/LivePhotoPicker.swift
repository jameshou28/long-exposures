//
//  LivePhotoPicker.swift
//  long-exposures
//
//  Wraps PHPickerViewController to pick a Live Photo or a video, and copies the
//  clip to a temp file we own. The picker runs outside the app, so no photo
//  library permission is needed and "limited access" can't get in the way.
//

import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

struct LivePhotoPicker: UIViewControllerRepresentable {

    /// called once, as soon as the picker closes. nil = cancelled.
    var onPick: (NSItemProvider?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .any(of: [.livePhotos, .videos])
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (NSItemProvider?) -> Void
        init(onPick: @escaping (NSItemProvider?) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onPick(results.first?.itemProvider)
        }
    }

    // MARK: loading

    /// copies the picked video, or a Live Photo's paired video, to a temp file.
    /// Can take a while when the item has to come down from iCloud.
    static func loadClip(from provider: NSItemProvider) async throws -> URL {
        if provider.canLoadObject(ofClass: PHLivePhoto.self) {
            return try await loadLivePhoto(from: provider)
        }
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
                // the provider's file is only valid inside this handler
                continuation.resume(with: Result {
                    guard let url else { throw error ?? ImportError.noVideoTrack }
                    let destination = ImportService.newTempURL(extension: url.pathExtension)
                    try FileManager.default.copyItem(at: url, to: destination)
                    return destination
                })
            }
        }
    }

    private static func loadLivePhoto(from provider: NSItemProvider) async throws -> URL {
        let photo: PHLivePhoto = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadObject(ofClass: PHLivePhoto.self) { object, error in
                continuation.resume(with: Result {
                    guard let photo = object as? PHLivePhoto else { throw error ?? ImportError.noPairedVideo }
                    return photo
                })
            }
        }
        let resources = PHAssetResource.assetResources(for: photo)
        guard let video = resources.first(where: { $0.type == .pairedVideo })
                ?? resources.first(where: { $0.type == .fullSizePairedVideo }) else {
            throw ImportError.noPairedVideo
        }
        let destination = ImportService.newTempURL()
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: video, toFile: destination, options: options)
        return destination
    }
}
