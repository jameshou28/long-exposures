//
//  TimelineStrip.swift
//  long-exposures
//
//  A strip of thumbnails with two range handles. The handles sit outside the
//  range they mark, so they can't cover each other however short it gets.
//

import SwiftUI

struct TimelineStrip: View {

    /// evenly spaced pictures; independent of how many positions there are
    let thumbnails: [UIImage]
    let count: Int
    @Binding var selectionStart: Int
    @Binding var selectionEnd: Int
    /// what VoiceOver reads for a position
    var valueLabel: (Int) -> String = { "Frame \($0 + 1)" }

    private let height: CGFloat = 60
    private let handleWidth: CGFloat = 16
    fileprivate static let touchWidth: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width - handleWidth * 2)
            let slot = width / CGFloat(max(count, 1))
            let lower = CGFloat(selectionStart) * slot
            let upper = CGFloat(selectionEnd + 1) * slot

            ZStack(alignment: .topLeading) {
                thumbnailRow(width: width)
                    .overlay(alignment: .leading) { scrim.frame(width: lower) }
                    .overlay(alignment: .trailing) { scrim.frame(width: max(0, width - upper)) }
                    .offset(x: handleWidth)

                // the frame joining the two handles
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.tint, lineWidth: 3)
                    .frame(width: upper - lower + handleWidth * 2, height: height)
                    .offset(x: lower)
                    .allowsHitTesting(false)

                handle(isStart: true, slot: slot)
                    .offset(x: lower + handleWidth - Self.touchWidth)
                handle(isStart: false, slot: slot)
                    .offset(x: upper + handleWidth)
            }
        }
        .frame(height: height)
        .sensoryFeedback(.selection, trigger: selectionStart)
        .sensoryFeedback(.selection, trigger: selectionEnd)
    }

    private var scrim: some View {
        Theme.base.opacity(0.7).allowsHitTesting(false)
    }

    private func thumbnailRow(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, image in
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width / CGFloat(max(thumbnails.count, 1)), height: height)
                    .clipped()
            }
        }
        .frame(width: width, height: height)
        .background(Theme.panel)
        .accessibilityHidden(true)
    }

    private func handle(isStart: Bool, slot: CGFloat) -> some View {
        StripHandle(isStart: isStart, index: isStart ? selectionStart : selectionEnd, count: count,
                    slot: slot, size: CGSize(width: handleWidth, height: height), valueLabel: valueLabel) {
            set(isStart: isStart, to: $0)
        }
    }

    private func set(isStart: Bool, to index: Int) {
        if isStart {
            selectionStart = min(max(index, 0), selectionEnd)
        } else {
            selectionEnd = max(min(index, count - 1), selectionStart)
        }
    }
}

private struct StripHandle: View {

    let isStart: Bool
    let index: Int
    let count: Int
    let slot: CGFloat
    let size: CGSize
    let valueLabel: (Int) -> String
    let move: (Int) -> Void

    /// where this handle was when the drag began. Resets itself however the drag ends.
    @GestureState private var origin: Int?

    var body: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: isStart ? 6 : 0, bottomLeadingRadius: isStart ? 6 : 0,
            bottomTrailingRadius: isStart ? 0 : 6, topTrailingRadius: isStart ? 0 : 6)
            .fill(.tint)
            .frame(width: size.width, height: size.height)
            .overlay {
                Image(systemName: isStart ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.base)
            }
            // the touch target grows outward, away from the other handle
            .frame(width: TimelineStrip.touchWidth, alignment: isStart ? .trailing : .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($origin) { _, origin, _ in origin = origin ?? index }
                    .onChanged { value in
                        move((origin ?? index) + Int((value.translation.width / slot).rounded()))
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(isStart ? "Range start" : "Range end")
            .accessibilityValue(valueLabel(index))
            .accessibilityAdjustableAction { direction in
                let step = max(1, count / 100)
                move(index + (direction == .increment ? step : -step))
            }
    }
}
