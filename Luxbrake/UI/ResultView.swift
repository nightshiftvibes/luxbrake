import SwiftUI

struct ResultView: View {
    let recommendation: Recommendation
    var kelvin: Int?
    /// Extra info per owned strength, e.g. "ND32/PL · Freewell".
    var ownedDetail: [Int: String] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var idealFilterSize: CGFloat = 20
    @ScaledMetric(relativeTo: .subheadline) private var idealSettingsSize: CGFloat = 15

    var body: some View {
        VStack(spacing: 12) {
            if let owned = recommendation.bestOwned, let verdict = ResultVerdict.owned(recommendation) {
                ownedCard(owned, verdict)
            } else {
                idealCard
                Card {
                    Label("Add your ND filters in the “Filters” tab, and the app picks from what you own.",
                          systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.dim)
                }
            }
        }
    }

    private func ownedCard(_ s: ExposureSettings, _ verdict: ResultVerdict) -> some View {
        let color = verdict.isGood ? Theme.good : Theme.accent
        return Card(highlight: color) {
            // The badge moves below the label where the row is too wide.
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize {
                    HStack {
                        ownedLabel
                        Spacer()
                        badge(verdict, color)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    ownedLabel
                    badge(verdict, color)
                }
            }
            SettingsGrid(settings: s, headline: verdict.headline, kelvin: kelvin, detail: ownedDetail[s.filterStops])
            Hints(hints: verdict.hints)
            if let comparison = verdict.comparison {
                Divider().overlay(Theme.stroke)
                idealHint(comparison)
            }
        }
    }

    private var ownedLabel: some View { SectionLabel(text: String(localized: "From your filters")) }

    @ViewBuilder
    private func badge(_ verdict: ResultVerdict, _ color: Color) -> some View {
        if let badge = verdict.badge {
            Label(badge.text, systemImage: verdict.isGood ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
    }

    /// Inline pointer to the ideal filter when the owned one isn't it.
    private func idealHint(_ comparison: ResultVerdict.Comparison) -> some View {
        let ideal = recommendation.ideal
        let fine = comparison == .barelyVisible
        let title = Text("Ideal:").foregroundStyle(Theme.dim)
        // Stays smaller than the headline of the card.
        let filter = Text(ideal.filterLabel).font(Theme.display(min(idealFilterSize, 34), weight: .bold))
            .foregroundStyle(fine ? .primary : Theme.accent)
        let settings = Text(verbatim: "\(Exposure.shutterLabel(ideal.shutter)) · ISO \(Int(ideal.iso)) · \(Int(ideal.shutterAngle.rounded()))°")
            .font(Theme.display(min(idealSettingsSize, 28), weight: .medium))
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: fine ? "info.circle" : "cart")
                .font(.title3)
                .foregroundStyle(fine ? Theme.dim : Theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                // The settings go below as a whole where the row is too wide.
                ViewThatFits(in: .horizontal) {
                    if !typeSize.isAccessibilitySize {
                        HStack(alignment: .firstTextBaseline, spacing: 8) { title; filter; settings }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) { title; filter }
                            settings
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) { title; filter; settings }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                Text(comparison.text)
                    .font(.footnote)
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    private var idealCard: some View {
        let s = recommendation.ideal
        let verdict = ResultVerdict.bestCase(recommendation)
        return Card(highlight: Theme.accent) {
            SectionLabel(text: String(localized: verdict.bestCaseHeading.text))
            SettingsGrid(settings: s, headline: verdict.headline, kelvin: kelvin)
            Hints(hints: verdict.hints)
        }
    }
}

private struct SettingsGrid: View {
    let settings: ExposureSettings
    let headline: ResultVerdict.Headline
    var kelvin: Int?
    var detail: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var stackedValueSize: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(headline.text)
                    .font(Theme.display(40, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let detail {
                    Text(detail).font(.footnote.weight(.medium)).foregroundStyle(Theme.dim)
                }
            }

            if typeSize.isAccessibilitySize {
                stackedValues
            } else {
                // Closer together on a small iPhone, before anything would have to wrap.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 22) { values(size: 22) }
                    HStack(alignment: .top, spacing: 12) { values(size: 22) }
                    stackedValues
                }
            }
        }
    }

    /// Below each other, with values that grow with the text but stay smaller than the headline.
    private var stackedValues: some View {
        VStack(alignment: .leading, spacing: 8) { values(size: min(stackedValueSize, 34)) }
    }

    @ViewBuilder
    private func values(size: CGFloat) -> some View {
        value("Shutter", Exposure.shutterLabel(settings.shutter), size: size)
        value("ISO", "\(Int(settings.iso))", size: size)
        value("Angle", "\(Int(settings.shutterAngle.rounded()))°", size: size)
        if let kelvin {
            value("White balance", "\(kelvin) K", size: size)
        }
    }

    private func value(_ title: LocalizedStringKey, _ value: String, size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2.weight(.medium)).foregroundStyle(Theme.dim)
            Text(value).font(Theme.display(size))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

private struct Hints: View {
    let hints: [ResultVerdict.Hint]

    var body: some View {
        if !hints.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(hints, id: \.self) { hint in
                    Label(hint.text, systemImage: hint.symbol)
                        .font(.footnote)
                        .foregroundStyle(hint.isWarning ? Theme.warn : Theme.dim)
                }
            }
        }
    }
}

// MARK: - Texts

/// Not private, so a test can tell the two apart: English says "Best case" either way,
/// German calls the filter ideal only when it is.
extension ResultVerdict.BestCaseHeading {
    var text: LocalizedStringResource {
        switch self {
        case .ideal: "Best case"
        case .bestPossible: LocalizedStringResource("Best case (exposure missed)", defaultValue: "Best case")
        }
    }
}

private extension ResultVerdict.Badge {
    var text: String {
        switch self {
        case .ideal: String(localized: "Ideal")
        case .goodFit: String(localized: "Good fit")
        case .compromise: String(localized: "Compromise")
        }
    }
}

private extension ResultVerdict.Headline {
    var text: String {
        switch self {
        case .filter(let stops): Exposure.ndLabel(stops: stops)
        case .noFilter: String(localized: "No filter")
        case .noFilterNeeded: String(localized: "No filter needed")
        }
    }
}

private extension ResultVerdict.Comparison {
    var text: String {
        switch self {
        case .barelyVisible: String(localized: "Barely visible difference – not worth buying for this.")
        case .noneFits: String(localized: "None of your filters fits this light.")
        case .tooWeak(1): String(localized: "Your filter is 1 stop too weak.")
        case .tooWeak(let stops): String(localized: "Your filter is \(stops) stops too weak.")
        case .tooStrong(1): String(localized: "Your filter is 1 stop too strong.")
        case .tooStrong(let stops): String(localized: "Your filter is \(stops) stops too strong.")
        }
    }
}

private extension ResultVerdict.Hint {
    var text: String {
        switch self {
        case .shutterFaster(let stops):
            String(localized: "Shutter \(stops, format: .oneDecimal) stops faster than 180° → less motion blur, movement looks choppier.")
        case .shutterSlower:
            String(localized: "Shutter slower than 180° → more motion blur.")
        case .noise(let iso):
            String(localized: "ISO \(String(Int(iso))) → visible noise possible.")
        case .tooDark(let ev):
            String(localized: "Image \(ev, format: .oneDecimal) EV too dark – use a weaker filter.")
        case .notEnoughLight(let ev):
            String(localized: "Image \(ev, format: .oneDecimal) EV too dark – not enough light.")
        case .tooBright(let ev):
            String(localized: "Image \(ev, format: .oneDecimal) EV too bright – use a stronger filter.")
        }
    }

    var symbol: String {
        switch self {
        case .shutterFaster: "hare"
        case .shutterSlower: "tortoise"
        case .noise: "circle.dotted"
        case .tooDark, .notEnoughLight: "moon"
        case .tooBright: "sun.max"
        }
    }
}
