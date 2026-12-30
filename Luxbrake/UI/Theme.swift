import SwiftUI
import UIKit

/// "Cockpit" look (dark) plus a high-contrast light "sun mode" for bright daylight.
/// Colors switch automatically with the color scheme set in `LuxbrakeApp`.
enum Theme {
    static let bg = dyn(dark: (0.04, 0.05, 0.06, 1), light: (1, 1, 1, 1))
    static let card = dyn(dark: (0.09, 0.10, 0.12, 1), light: (0.94, 0.94, 0.95, 1))
    static let chip = dyn(dark: (1, 1, 1, 0.07), light: (0, 0, 0, 0.07))
    static let stroke = dyn(dark: (1, 1, 1, 0.10), light: (0, 0, 0, 0.18))
    static let accent = dyn(dark: (1.0, 0.69, 0.13, 1), light: (0.72, 0.32, 0.0, 1))
    static let good = dyn(dark: (0.30, 0.86, 0.55, 1), light: (0.0, 0.45, 0.22, 1))
    /// Text on a `good` surface.
    static let onGood = dyn(dark: (0.04, 0.05, 0.06, 1), light: (1, 1, 1, 1))
    static let warn = dyn(dark: (1.0, 0.45, 0.38, 1), light: (0.75, 0.10, 0.05, 1))
    /// Secondary text.
    static let dim = dyn(dark: (1, 1, 1, 0.72), light: (0, 0, 0, 0.70))

    static func display(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    private typealias RGBA = (CGFloat, CGFloat, CGFloat, CGFloat)

    private static func dyn(dark: RGBA, light: RGBA) -> Color {
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
    }
}

struct Card<Content: View>: View {
    var highlight: Color? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(highlight?.opacity(0.7) ?? Theme.stroke, lineWidth: highlight == nil ? 1 : 2)
            )
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.dim)
            // Shrinks at the largest text sizes instead of breaking inside a word.
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
}
