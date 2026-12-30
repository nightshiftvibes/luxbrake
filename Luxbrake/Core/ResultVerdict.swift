import Foundation

/// What the result card says about one option: badge, headline, comparison with the
/// ideal filter and hints. Only cases and numbers; `ResultView` turns them into text.
struct ResultVerdict: Equatable {
    enum Badge: Equatable { case ideal, goodFit, compromise }

    /// The heading of the card without owned filters.
    enum BestCaseHeading: Equatable { case ideal, bestPossible }

    enum Headline: Equatable {
        case filter(stops: Int)
        /// No filter is mounted, although one would be better.
        case noFilter
        case noFilterNeeded
    }

    /// How the owned option compares with the ideal filter.
    enum Comparison: Equatable {
        case barelyVisible
        /// The best owned option is no filter at all.
        case noneFits
        case tooWeak(stops: Int)
        case tooStrong(stops: Int)
    }

    enum Hint: Hashable {
        case shutterFaster(stops: Double)
        case shutterSlower
        case noise(iso: Double)
        case tooDark(ev: Double)
        /// Too dark with no filter mounted, so a weaker filter cannot help.
        case notEnoughLight(ev: Double)
        case tooBright(ev: Double)

        /// Warnings always show; the others only when the option is not a good one.
        var isWarning: Bool {
            if case .shutterFaster(let stops) = self { return stops > 1.0 }
            return true
        }

        fileprivate var kind: Kind {
            switch self {
            case .shutterFaster: .choppy
            case .shutterSlower: .blurry
            case .noise: .noise
            case .tooDark, .notEnoughLight: .dark
            case .tooBright: .bright
            }
        }
    }

    /// What a warning is about, without its numbers.
    fileprivate enum Kind { case choppy, blurry, noise, dark, bright }

    /// From this exposure error on (in EV, either way) the card warns and is not green.
    static let visibleExposureError = 0.4

    /// Nil on the card without owned filters, and for the ideal filter when even that
    /// misses the exposure: nothing better exists, but it is no "Ideal" either.
    let badge: Badge?
    let headline: Headline
    /// Nil when the option is the ideal one.
    let comparison: Comparison?
    let hints: [Hint]

    /// The card gets the green seal and frame.
    var isGood: Bool { badge == .ideal || badge == .goodFit }

    /// False when the image stays visibly too dark or too bright, so even the best filter is not ideal.
    var meetsExposure: Bool { !hints.contains { $0.kind == .dark || $0.kind == .bright } }

    var bestCaseHeading: BestCaseHeading { meetsExposure ? .ideal : .bestPossible }

    /// The best option from the user's own filters. Nil when there are none.
    static func owned(_ recommendation: Recommendation) -> ResultVerdict? {
        guard let option = recommendation.bestOwned else { return nil }
        let ideal = recommendation.ideal
        let isIdeal = recommendation.ownsIdeal
        let hints = hints(for: option)
        // "Barely visible" would be wrong next to a warning that the ideal filter does not have.
        let extraWarnings = warnings(hints).subtracting(warnings(self.hints(for: ideal)))
        let fits = recommendation.ownedIsGoodEnough && extraWarnings.isEmpty
        let exposed = abs(option.exposureError) <= visibleExposureError

        let badge: Badge? = if isIdeal { exposed ? .ideal : nil } else { fits && exposed ? .goodFit : .compromise }

        let missing = recommendation.missingStops
        let comparison: Comparison? =
            if isIdeal { nil }
            else if badge == .goodFit { .barelyVisible }
            else if option.filterStops == 0 { .noneFits }
            else if missing > 0 { .tooWeak(stops: missing) }
            else { .tooStrong(stops: -missing) }

        let headline: Headline = option.filterStops > 0 ? .filter(stops: option.filterStops)
            : ideal.filterStops == 0 ? .noFilterNeeded : .noFilter

        return ResultVerdict(badge: badge, headline: headline, comparison: comparison,
                             hints: hints.filter { $0.isWarning || badge == .compromise })
    }

    /// The best option of the full catalog, shown while the user has no filters.
    static func bestCase(_ recommendation: Recommendation) -> ResultVerdict {
        let ideal = recommendation.ideal
        return ResultVerdict(badge: nil,
                             headline: ideal.filterStops == 0 ? .noFilterNeeded : .filter(stops: ideal.filterStops),
                             comparison: nil, hints: hints(for: ideal))
    }

    private static func warnings(_ hints: [Hint]) -> Set<Kind> { Set(hints.filter(\.isWarning).map(\.kind)) }

    private static func hints(for settings: ExposureSettings) -> [Hint] {
        var out: [Hint] = []
        let deviation = settings.shutterDeviation
        if deviation > 0.3 {
            out.append(.shutterFaster(stops: deviation))
        } else if deviation < -0.5 {
            // Up to ½ stop slower is normal fine-tuning with full-stop ISO – no hint.
            out.append(.shutterSlower)
        }
        if settings.iso > Exposure.cleanISO { out.append(.noise(iso: settings.iso)) }
        let error = settings.exposureError
        if error < -visibleExposureError {
            out.append(settings.filterStops == 0 ? .notEnoughLight(ev: -error) : .tooDark(ev: -error))
        } else if error > visibleExposureError {
            out.append(.tooBright(ev: error))
        }
        return out
    }
}
