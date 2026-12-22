// Liquid Glass on iOS 26 and later, with fallbacks for older systems. Glass is
// used for the controls and the header of each tab; text-heavy content sits on
// a plain material so it stays readable.
//
// Licensed under the GNU Affero General Public License v3.0 or later. See /LICENSE.

import SwiftUI
import UIKit

/// Colour behind the glass: without it there is nothing to refract.
struct Backdrop: View {
    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground)
            blob(.blue, size: 320, x: -130, y: -250)
            blob(.purple, size: 300, x: 150, y: -40)
            blob(.teal, size: 340, x: -90, y: 270)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func blob(_ color: Color, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(color.opacity(0.35))
            .frame(width: size, height: size)
            .blur(radius: 70)
            .offset(x: x, y: y)
    }
}

/// The header of a tab: a symbol, a title and one line of explanation.
struct HeaderPanel: View {
    let symbol: String
    let title: String
    let detail: String
    let tint: Color

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 44))
                .foregroundStyle(tint)
            Text(title).font(.title3.weight(.semibold))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassPanel(tint: tint)
    }
}

extension View {
    /// A content card.
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    @ViewBuilder func glassPanel(tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(tint.opacity(0.2)), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder func prominentGlassButton() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder func glassButton() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }
}
