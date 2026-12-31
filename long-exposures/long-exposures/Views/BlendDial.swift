//
//  BlendDial.swift
//  long-exposures
//
//  The darken / average / lighten control: a ticked scale that slides under a
//  fixed needle and catches at the three pure modes.
//

import SwiftUI

struct BlendDial: View {

    /// -1 = darken, 0 = average, +1 = lighten
    @Binding var bias: Double
    @State private var dragOrigin: Double?

    private let tickSpacing: CGFloat = 9
    private let ticksPerSide = 20
    private var travel: CGFloat { tickSpacing * CGFloat(ticksPerSide) }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                preset("Darken", -1, alignment: .leading)
                preset("Average", 0, alignment: .center)
                preset("Lighten", 1, alignment: .trailing)
            }
            scale
        }
        .sensoryFeedback(.impact(weight: .light), trigger: detent)
        .accessibilityElement()
        .accessibilityLabel("Blend")
        .accessibilityValue(BlendMode.label(forBias: Float(bias)))
        .accessibilityAdjustableAction { direction in
            bias = min(1, max(-1, bias + (direction == .increment ? 0.1 : -0.1)))
        }
    }

    /// changes only when the dial lands on a pure mode
    private var detent: Int? { [-1.0, 0, 1].contains(bias) ? Int(bias) : nil }

    private func preset(_ title: String, _ value: Double, alignment: Alignment) -> some View {
        // names the pure mode, or shows how far toward it the dial is
        let isActive = value == 0 ? bias == 0 : bias * value > 0
        let percent = value != 0 && isActive && abs(bias) < 1 ? " \(Int((abs(bias) * 100).rounded()))%" : ""
        return Button {
            bias = value
        } label: {
            Text(title + percent)
                .font(.subheadline.weight(isActive ? .semibold : .regular).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.inkMuted))
                .frame(maxWidth: .infinity, minHeight: 32, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var scale: some View {
        Canvas { context, size in
            let centre = size.width / 2 - CGFloat(bias) * travel
            for tick in -ticksPerSide...ticksPerSide {
                let x = centre + CGFloat(tick) * tickSpacing
                guard x > 0, x < size.width else { continue }
                let isPure = tick % ticksPerSide == 0
                let height: CGFloat = isPure ? 22 : tick % 5 == 0 ? 14 : 8
                context.fill(Path(CGRect(x: x - 0.75, y: (size.height - height) / 2, width: 1.5, height: height)),
                             with: .color(isPure ? Theme.ink : Theme.inkMuted.opacity(0.6)))
            }
        }
        .frame(height: 36)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay { Capsule().fill(.tint).frame(width: 3, height: 30) }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let origin = dragOrigin ?? bias
                    dragOrigin = origin
                    let raw = min(1, max(-1, origin - value.translation.width / travel))
                    let nearest = raw.rounded()
                    bias = abs(raw - nearest) < 0.04 ? nearest : (raw * 100).rounded() / 100
                }
                .onEnded { _ in dragOrigin = nil }
        )
    }
}
