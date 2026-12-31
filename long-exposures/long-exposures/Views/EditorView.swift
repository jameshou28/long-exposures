//
//  EditorView.swift
//  long-exposures
//
//  The editor: picture, timeline, blend dial and cleanup tools on one screen.
//

import SwiftUI

struct EditorView: View {

    @Bindable var model: EditorViewModel
    let onClose: () -> Void

    @State private var isExportPresented = false
    @State private var isConfirmingClose = false
    @GestureState private var isHolding = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            topBar
            preview
            VStack(spacing: 18) {
                timeline
                BlendDial(bias: $model.blendBias)
                tools
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)
        }
        .background(Theme.base)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // the controls have to fit beside the picture
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .background: model.enteredBackground()
            case .active: model.becameActive()
            default: break
            }
        }
        .sheet(isPresented: $isExportPresented) { ExportSheet(model: model) }
        .confirmationDialog("Discard this edit?", isPresented: $isConfirmingClose, titleVisibility: .visible) {
            Button("Discard", role: .destructive, action: onClose)
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("It hasn't been saved.")
        }
    }

    private var topBar: some View {
        HStack {
            IconButton(systemName: "xmark", label: "Close") {
                if model.hasUnsavedEdits { isConfirmingClose = true } else { onClose() }
            }
            Spacer()
            Button("Export") { isExportPresented = true }
                .font(.headline)
                .foregroundStyle(Theme.base)
                .padding(.horizontal, 18)
                .frame(height: 36)
                .background(.tint, in: RoundedRectangle(cornerRadius: 8))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .disabled(model.previewImage == nil)
        }
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .padding(.bottom, 4)
    }

    private var preview: some View {
        ZStack {
            Color.black
            if let error = model.previewError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(Theme.ink)
                    .padding()
            } else if let image = model.previewImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel("Blended preview")
                    .accessibilityHint("Touch and hold to see a single frame")
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .topTrailing) {
            if model.isBlending, model.previewImage != nil { ProgressView().padding(12) }
        }
        .overlay(alignment: .bottom) {
            Text(model.isComparing ? "Single frame" : "Hold to compare")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.base.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
                .padding(10)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($isHolding) { _, holding, _ in holding = true })
        .onChange(of: isHolding) { model.isComparing = isHolding }
    }

    private var timeline: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Frames \(model.selection.lowerBound + 1)–\(model.selection.upperBound + 1)")
                Spacer()
                Text("\(model.selection.count) of \(model.frameCount) blended")
                    .foregroundStyle(Theme.inkMuted)
            }
            .font(.footnote.monospacedDigit())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            TimelineStrip(thumbnails: model.thumbnails, count: model.frameCount,
                          selectionStart: $model.selectionStart, selectionEnd: $model.selectionEnd)
        }
    }

    private var tools: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                tool("Align", icon: "viewfinder", hint: "Sharpens the background of handheld clips",
                     isOn: $model.registrationEnabled)
                tool("Exposure", icon: "circle.lefthalf.filled", hint: "Evens out brightness between frames",
                     isOn: $model.normalizationEnabled)
                tool("Smooth", icon: "wind", hint: "Fills the gaps between frames",
                     isOn: $model.interpolationEnabled)
            }
            if model.flowUnavailable {
                Label("Smooth doesn't work on this clip, so nothing was changed.", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func tool(_ title: String, icon: String, hint: String, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(height: 22)
                Text(title).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(isOn.wrappedValue ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.ink))
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isOn.wrappedValue ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.line),
                                  lineWidth: isOn.wrappedValue ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
        .accessibilityAddTraits(isOn.wrappedValue ? [.isToggle, .isSelected] : .isToggle)
    }
}
