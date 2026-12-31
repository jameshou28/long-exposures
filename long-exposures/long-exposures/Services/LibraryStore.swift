//
//  LibraryStore.swift
//  long-exposures
//
//  In-app library: a jpeg per exposure, plus the clip it came from so it can be edited again.
//

import Foundation
import ImageIO
import Observation
import UIKit

@Observable
@MainActor
final class LibraryStore {

    private(set) var exposures: [Exposure] = []

    private let directory: URL
    private let indexURL: URL

    init(directory: URL = URL.documentsDirectory.appendingPathComponent("Exposures", isDirectory: true)) {
        self.directory = directory
        indexURL = directory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    func imageURL(for exposure: Exposure) -> URL {
        directory.appendingPathComponent(exposure.imageFileName)
    }

    func image(for exposure: Exposure) -> UIImage? {
        UIImage(contentsOfFile: imageURL(for: exposure).path)
    }

    /// a small version for the grid, decoded without loading the full-size image.
    @concurrent
    nonisolated static func thumbnail(at url: URL, maxPixels: Int = 400) async -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// where a new clip can be kept.
    func newClipURL() -> URL {
        directory.appendingPathComponent("\(UUID().uuidString).mov")
    }

    /// the kept clip, if this exposure can still be edited.
    func clipURL(for exposure: Exposure) -> URL? {
        guard let name = exposure.edit?.clipFileName else { return nil }
        let url = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// space taken by kept clips.
    var clipBytes: Int {
        exposures.compactMap(clipURL).reduce(0) {
            $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    @discardableResult
    func add(image: CGImage, modeLabel: String, frameCount: Int, edit: SavedEdit? = nil) throws -> Exposure {
        let exposure = Exposure(mode: modeLabel, frameCount: frameCount,
                                imageFileName: try write(image), edit: edit)
        exposures.insert(exposure, at: 0)
        try saveIndex()
        return exposure
    }

    /// replaces a saved exposure's picture and settings, keeping its place and date.
    @discardableResult
    func update(_ exposure: Exposure, image: CGImage, modeLabel: String, frameCount: Int,
                edit: SavedEdit?) throws -> Exposure {
        guard let index = exposures.firstIndex(where: { $0.id == exposure.id }) else {
            return try add(image: image, modeLabel: modeLabel, frameCount: frameCount, edit: edit)
        }
        let updated = Exposure(id: exposure.id, createdAt: exposure.createdAt, mode: modeLabel,
                               frameCount: frameCount, imageFileName: try write(image), edit: edit)
        let old = exposures[index]
        exposures[index] = updated
        try saveIndex()
        // only once the index no longer points at it
        try? FileManager.default.removeItem(at: imageURL(for: old))
        return updated
    }

    private func write(_ image: CGImage) throws -> String {
        let fileName = "\(UUID().uuidString).jpg"
        guard let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.95) else {
            throw NSError(domain: "LibraryStore", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Could not encode JPEG."])
        }
        try data.write(to: directory.appendingPathComponent(fileName))
        return fileName
    }

    func delete(_ exposure: Exposure) {
        try? FileManager.default.removeItem(at: imageURL(for: exposure))
        if let clip = clipURL(for: exposure) { try? FileManager.default.removeItem(at: clip) }
        exposures.removeAll { $0.id == exposure.id }
        try? saveIndex()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Exposure].self, from: data) else {
            exposures = []
            return
        }
        // drop any entries whose image file is missing (e.g. manual deletion).
        exposures = decoded.filter { FileManager.default.fileExists(atPath: imageURL(for: $0).path) }
    }

    private func saveIndex() throws {
        let data = try JSONEncoder().encode(exposures)
        try data.write(to: indexURL, options: .atomic)
    }
}
