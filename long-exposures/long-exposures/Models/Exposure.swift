//
//  Exposure.swift
//  long-exposures
//
//  A saved long-exposure (jpeg) in the in-app library
//

import Foundation

/// everything needed to open a saved exposure in the editor again.
struct SavedEdit: Codable, Hashable {
    var clipFileName: String
    var times: [Double] // the picked frames, in seconds into the kept clip
    var start: Int
    var end: Int
    var bias: Double
    var align: Bool
    var matchExposure: Bool
    var smooth: Bool
}

struct Exposure: Identifiable, Codable, Hashable {
    let id: UUID
    let createdAt: Date
    let mode: String // BlendMode raw label
    let frameCount: Int // num of frames blended
    let imageFileName: String // file name
    let edit: SavedEdit? // nil for exposures saved before 1.3, or without a clip

    init(id: UUID = UUID(), createdAt: Date = Date(), mode: String, frameCount: Int, imageFileName: String,
         edit: SavedEdit? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.mode = mode
        self.frameCount = frameCount
        self.imageFileName = imageFileName
        self.edit = edit
    }
}

extension BlendMode {
    var label: String {
        switch self {
        case .average: return "average"
        case .lighten: return "lighten"
        case .darken:  return "darken"
        }
    }

    static func label(forBias bias: Float) -> String {
        let b = min(max(bias, -1), 1)
        if abs(b) < 0.05 { return "average" }
        let direction = b > 0 ? "lighten" : "darken"
        let percent = Int((abs(b) * 100).rounded())
        return percent >= 95 ? direction : "\(direction) \(percent)%"
    }
}