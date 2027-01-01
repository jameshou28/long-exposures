//
//  CameraPriming.swift
//  long-exposures
//
//  Explains why the camera is needed before the system asks.
//

import SwiftUI

struct CameraPriming: View {

    let onContinue: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Use the camera").font(.title2.weight(.semibold))
            Text("Lapse records with exposure and white balance locked, so the frames blend cleanly. Recordings stay on your phone.")
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Button("Continue", action: onContinue).buttonStyle(PrimaryButtonStyle())
            Button("Not now", action: onCancel).buttonStyle(SecondaryButtonStyle())
        }
        .foregroundStyle(Theme.ink)
        .padding(20)
        .padding(.top, 16)
        .background(Theme.base)
        .presentationDetents([.height(320), .large])
    }
}
