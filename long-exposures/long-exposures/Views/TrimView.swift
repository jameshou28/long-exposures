//
//  TrimView.swift
//  long-exposures
//
//  Shown for clips with more frames than one exposure can use. Picks which part
//  of the clip to pull frames from.
//

import SwiftUI
import AVFoundation

struct PendingClip: Identifiable {
    let id = UUID()
    let url: URL
    let info: ClipInfo
}

struct TrimView: View {

    let clip: PendingClip
    let onCancel: () -> Void
    let onUse: (ClosedRange<Double>) -> Void

    @State private var player: AVPlayer
    @State private var thumbnails: [UIImage] = []
    @State private var start = 0
    @State private var end: Int
    /// timeline positions; fine enough to land within 0.1 s on clips up to 100 s
    private let steps: Int

    init(clip: PendingClip, onCancel: @escaping () -> Void, onUse: @escaping (ClosedRange<Double>) -> Void) {
        self.clip = clip
        self.onCancel = onCancel
        self.onUse = onUse
        steps = min(1000, max(2, Int(clip.info.duration * 10)))
        _end = State(initialValue: steps - 1)
        _player = State(initialValue: AVPlayer(url: clip.url))
    }

    private var seconds: ClosedRange<Double> {
        let unit = clip.info.duration / Double(steps)
        return Double(start) * unit...Double(end + 1) * unit
    }
    private var length: Double { seconds.upperBound - seconds.lowerBound }
    private var framesUsed: Int {
        let available = Double(clip.info.estimatedFrames) * length / max(clip.info.duration, .ulpOfOne)
        return min(ImportService.maxFrames, max(1, Int(available.rounded())))
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                IconButton(systemName: "xmark", label: "Cancel", action: onCancel)
                Spacer()
            }
            .overlay { Text("Choose a part").font(.headline) }
            .padding(.horizontal, 8)

            PlayerView(player: player)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Clip preview")

            VStack(spacing: 10) {
                HStack {
                    Text("\(framesUsed) frames across \(length, specifier: "%.1f") s")
                    Spacer()
                    Text("\(seconds.lowerBound, specifier: "%.1f")–\(seconds.upperBound, specifier: "%.1f") s")
                        .foregroundStyle(Theme.inkMuted)
                }
                .font(.footnote.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                TimelineStrip(thumbnails: thumbnails, count: steps,
                              selectionStart: $start, selectionEnd: $end,
                              valueLabel: { String(format: "%.1f seconds", Double($0) * clip.info.duration / Double(steps)) })
                Text("A shorter part gives smoother motion. A longer one covers more time.")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)

            Button("Use this part") { onUse(seconds) }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
        .background(Theme.base)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // the controls have to fit beside the picture
        .task { thumbnails = await Self.thumbnails(for: clip) }
        .onChange(of: start) { seek(to: seconds.lowerBound) }
        .onChange(of: end) { seek(to: seconds.upperBound) }
        .onDisappear { player.pause() }
    }

    private func seek(to time: Double) {
        let slack = CMTime(seconds: 0.1, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600),
                    toleranceBefore: slack, toleranceAfter: slack)
    }

    private static func thumbnails(for clip: PendingClip) async -> [UIImage] {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        let slots = 12
        let times = (0..<slots).map {
            CMTime(seconds: (Double($0) + 0.5) / Double(slots) * clip.info.duration, preferredTimescale: 600)
        }
        var images: [UIImage] = []
        for await result in generator.images(for: times) {
            if let image = try? result.image { images.append(UIImage(cgImage: image)) }
        }
        return images
    }
}

/// a bare player layer: no transport controls to compete with the trim handles.
private struct PlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }
    func updateUIView(_ view: LayerView, context: Context) {}

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
