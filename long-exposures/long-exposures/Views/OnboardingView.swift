//
//  OnboardingView.swift
//  long-exposures
//
//  A short first-launch intro. Shown once (gated on AppSettings.hasSeenOnboarding);
//  re-openable from Settings.
//

import SwiftUI

struct OnboardingView: View {

    /// Called when the user finishes or skips the intro.
    let onFinish: () -> Void

    @State private var page = 0
    @State private var start = 2
    @State private var end = 9
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let pageCount = 3
    private static let stripFrames: [UIImage] = {
        guard let strip = UIImage(resource: .sampleStrip).cgImage else { return [] }
        let width = strip.width / 12
        return (0..<12).compactMap {
            strip.cropping(to: CGRect(x: $0 * width, y: 0, width: width, height: strip.height)).map(UIImage.init)
        }
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: onFinish)
                    .foregroundStyle(Theme.inkMuted)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 20)

            TabView(selection: $page) {
                card("Make a long exposure",
                     "Lapse blends the frames of a Live Photo or video into one photo. It all happens on your phone.") {
                    picture(.sampleNight)
                }
                .tag(0)
                card("You pick the frames",
                     "Drag the handles to choose which frames go in. Try it here.") {
                    VStack(spacing: 20) {
                        TimelineStrip(thumbnails: Self.stripFrames, count: 12,
                                      selectionStart: $start, selectionEnd: $end)
                        Text("\(end - start + 1) of 12 frames")
                            .font(.title3.monospacedDigit())
                            .foregroundStyle(Theme.inkMuted)
                    }
                    .padding(.horizontal, 20)
                }
                .tag(1)
                card("Choose the blend",
                     "The same clip three ways. Average blurs motion, Lighten keeps bright things, Darken keeps dark ones.") {
                    HStack(alignment: .top, spacing: 2) {
                        labelled("Darken", .sampleDarken)
                        labelled("Average", .sampleAverage)
                        labelled("Lighten", .sampleLighten)
                    }
                }
                .tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 6) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.line))
                        .frame(width: 24, height: 3)
                }
            }
            .padding(.vertical, 16)
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(Self.pageCount)")

            Button(page < Self.pageCount - 1 ? "Next" : "Get started") {
                if page < Self.pageCount - 1 {
                    withAnimation(reduceMotion ? nil : .default) { page += 1 }
                } else {
                    onFinish()
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.base)
    }

    private func card(_ title: String, _ text: String, @ViewBuilder visual: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            visual().frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.title.weight(.bold))
                Text(text).foregroundStyle(Theme.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
        }
    }

    private func picture(_ resource: ImageResource) -> some View {
        Color.clear
            .overlay { Image(resource).resizable().scaledToFill() }
            .clipped()
            .accessibilityHidden(true)
    }

    private func labelled(_ title: String, _ resource: ImageResource) -> some View {
        VStack(spacing: 10) {
            picture(resource).aspectRatio(0.5, contentMode: .fit)
            Text(title).font(.subheadline.weight(.medium))
        }
    }
}
