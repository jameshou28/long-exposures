//
//  Theme.swift
//  long-exposures
//
//  The few colours and button styles every screen shares. Blue (the accent
//  colour) only ever marks something active.
//

import SwiftUI

enum Theme {
    static let base = Color(red: 0.043, green: 0.047, blue: 0.055)
    static let panel = Color(red: 0.094, green: 0.106, blue: 0.122)
    static let line = Color(red: 0.204, green: 0.227, blue: 0.259)
    static let ink = Color(red: 0.945, green: 0.953, blue: 0.961)
    static let inkMuted = Color(red: 0.682, green: 0.706, blue: 0.737)
}

/// solid blue: the one main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isEnabled ? Theme.base : Theme.inkMuted)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.panel),
                        in: RoundedRectangle(cornerRadius: 10))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// outlined: everything else.
struct SecondaryButtonStyle: ButtonStyle {
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 52)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// a square icon button with a full-size touch target.
struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
