//
//  ExportService.swift
//  long-exposures
//
//  Export sizes, and saving to the system Photos library.
//

import Foundation
import Photos
import UIKit

enum ExportResolution: String, Hashable, CaseIterable {
    case full // native frame resolution
    case standard // long edge capped for smaller files/faster save

    var longEdgeCap: CGFloat? {
        switch self {
        case .full: return nil
        case .standard: return 2048
        }
    }
}

enum ExportService {

    /// saves an image to the system photos library.
    static func saveToPhotos(_ image: CGImage) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ImportError.photosAccessDenied
        }
        let uiImage = UIImage(cgImage: image)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: uiImage)
        }
    }

    /// saves a video file to the system photos library.
    static func saveVideoToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw ImportError.photosAccessDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }
}
