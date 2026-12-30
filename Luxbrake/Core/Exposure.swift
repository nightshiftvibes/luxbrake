import Foundation

// MARK: - Result types

struct ExposureSettings: Equatable {
    /// Filter strength in stops (0 = no filter).
    let filterStops: Int
    let fps: Double
    let shutter: Double
    let iso: Double
    /// Remaining exposure error in EV. Positive = too bright, negative = too dark.
    let exposureError: Double
    /// Stops faster than the 180° rule (negative = slower).
    let shutterDeviation: Double
    /// Lower is better.
    let score: Double

    var shutterAngle: Double { 360 * shutter * fps }
    var filterLabel: String { Exposure.ndLabel(stops: filterStops) }
}

struct Recommendation: Equatable {
    let ev: Double
    /// Best filter in the full catalog.
    let ideal: ExposureSettings
    /// Best option from the user's inventory (incl. "no filter"). Nil when inventory is empty.
    let bestOwned: ExposureSettings?

    var ownsIdeal: Bool { bestOwned?.filterStops == ideal.filterStops }
    /// Owned option is practically as good as the ideal one
    /// (≈ up to 1 stop off the 180° rule – barely visible in footage).
    var ownedIsGoodEnough: Bool {
        guard let bestOwned else { return false }
        return bestOwned.score - ideal.score < 0.8
    }

    /// How many stops the owned filter is too weak (+) or too strong (−) compared to the ideal.
    var missingStops: Int {
        ideal.filterStops - (bestOwned?.filterStops ?? 0)
    }
}

// MARK: - Math

enum Exposure {
    /// Above this ISO, noise becomes clearly visible – penalised harder.
    static let cleanISO: Double = 400

    /// Nominal ISO values in 1/3 stops across the validator's range (25 … 409600).
    static let isoThirdStops: [Double] = [
        25, 32, 40, 50, 64, 80,
        100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600,
        2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800,
        16000, 20000, 25600, 32000, 40000, 51200, 64000, 80000, 102400,
        128000, 160000, 204800, 256000, 320000, 409600,
    ]
    /// Full-stop ISO values 100·2ⁿ across the validator's range (25 … 409600).
    static let isoFullStops: [Double] = (-2...12).map { 100 * pow(2, Double($0)) }

    /// ISO values the drone shows in Auto mode for this profile: every third
    /// stop between the lowest isoMin and the highest isoMax of its color profiles.
    static func autoISOSteps(_ video: DroneProfile.Video) -> [Double] {
        let lo = video.colorProfiles.map(\.isoMin).min() ?? 100
        let hi = video.colorProfiles.map(\.isoMax).max() ?? 100
        return isoThirdStops.filter { $0 >= lo && $0 <= hi }
    }

    /// Filters commonly sold for the drone (ND8 … ND256) – used for the "ideal" suggestion.
    static let catalogStops = Array(3...8)
    /// Strengths the user can put into the inventory (ND4 … ND1000).
    static let inventoryStops = Array(2...10)

    static func ndFactor(stops: Int) -> Int {
        stops == 10 ? 1000 : 1 << stops
    }

    static func ndLabel(stops: Int) -> String {
        stops == 0 ? String(localized: "No filter") : "ND\(ndFactor(stops: stops))"
    }

    static func shutterLabel(_ t: Double) -> String {
        if t >= 1 { return String(format: "%.0fs", t) }
        return "1/\(Int((1 / t).rounded()))"
    }

    /// Scene light value at ISO 100.
    static func ev100(aperture: Double, shutter: Double, iso: Double) -> Double {
        log2(aperture * aperture / shutter) - log2(iso / 100)
    }

    // MARK: Settings for one filter

    /// Best manual settings for one filter: searches all selectable ISO × shutter
    /// combinations and picks the one with the lowest score. Nil when the profile
    /// leaves no candidate (unknown fps or color profile, or an empty ISO range);
    /// the validator rules that out for real profiles.
    static func settings(ev: Double, filterStops: Int, fps: Double, profile: DroneProfile,
                         colorProfileID: String, aperture: Double,
                         thirdStopISO: Bool = false) -> ExposureSettings? {
        let video = profile.video
        guard let color = video.colorProfiles.first(where: { $0.id == colorProfileID }),
              let rate = video.frameRates.first(where: { $0.fps == fps })
        else { return nil }
        let isoLimits = video.isoLimits(for: color, at: rate)

        let n2 = aperture * aperture
        let evEff = ev - Double(filterStops)
        let target = 1 / (2 * fps)        // 180° rule
        let slowest = 1 / fps             // can't be slower than one frame
        let tExact = n2 / pow(2, evEff)   // correct shutter at ISO 100

        let eps = 1e-9
        let isos = (thirdStopISO ? isoThirdStops : isoFullStops)
            .filter { $0 >= isoLimits.min && $0 <= isoLimits.max }
        let shutters = video.shutterDenominators(for: rate).map { 1 / $0 }
            .filter { $0 <= slowest + eps }

        var best: ExposureSettings?
        for iso in isos {              // ascending → ties go to the lower ISO
            for t in shutters {
                let error = log2((t * iso) / (tExact * 100))
                let deviation = log2(target / t)

                var score = max(0, deviation) * 1.0 + max(0, -deviation) * 2.0
                score += log2(iso / 100) * 0.5 + max(0, log2(iso / cleanISO)) * 1.5
                score += abs(error) * 4

                if let current = best, score >= current.score - 1e-9 { continue }
                best = ExposureSettings(
                    filterStops: filterStops, fps: fps, shutter: t, iso: iso,
                    exposureError: error, shutterDeviation: deviation, score: score
                )
            }
        }
        return best
    }

    // MARK: Recommendation

    /// Nil when the profile leaves no candidate (see `settings`).
    static func recommend(ev: Double, ownedStops: [Int], fps: Double, profile: DroneProfile,
                          colorProfileID: String, aperture: Double,
                          thirdStopISO: Bool = false) -> Recommendation? {
        func best(of stops: [Int]) -> ExposureSettings? {
            stops
                .compactMap {
                    settings(ev: ev, filterStops: $0, fps: fps, profile: profile,
                             colorProfileID: colorProfileID, aperture: aperture,
                             thirdStopISO: thirdStopISO)
                }
                // ties → weaker filter
                .min { ($0.score, $0.filterStops) < ($1.score, $1.filterStops) }
        }
        guard let ideal = best(of: [0] + Set(catalogStops + ownedStops).sorted()) else { return nil }
        let owned = ownedStops.isEmpty ? nil : best(of: [0] + Set(ownedStops).sorted())
        return Recommendation(ev: ev, ideal: ideal, bestOwned: owned)
    }
}

// MARK: - Scene presets (manual input)

enum ScenePreset: String, CaseIterable, Identifiable {
    case snow, sunny, hazy, overcast, heavyOvercast, goldenHour, sunset, dusk

    var id: String { rawValue }

    var label: String {
        switch self {
        case .snow: String(localized: "Snow / beach, sun")
        case .sunny: String(localized: "Sunny")
        case .hazy: String(localized: "Partly cloudy")
        case .overcast: String(localized: "Cloudy")
        case .heavyOvercast: String(localized: "Overcast")
        case .goldenHour: String(localized: "Golden hour")
        case .sunset: String(localized: "Sunset")
        case .dusk: String(localized: "Dusk")
        }
    }

    var symbol: String {
        switch self {
        case .snow: "snowflake"
        case .sunny: "sun.max.fill"
        case .hazy: "cloud.sun.fill"
        case .overcast: "cloud.fill"
        case .heavyOvercast: "smoke.fill"
        case .goldenHour: "sun.horizon.fill"
        case .sunset: "sunset.fill"
        case .dusk: "moon.haze.fill"
        }
    }

    var ev: Double {
        switch self {
        case .snow: 16
        case .sunny: 15
        case .hazy: 14
        case .overcast: 13
        case .heavyOvercast: 12
        case .goldenHour: 12
        case .sunset: 11
        case .dusk: 8
        }
    }

    /// Suggested white balance in Kelvin.
    var kelvin: Int {
        switch self {
        case .snow, .sunny: 5600
        case .hazy: 6000
        case .overcast, .heavyOvercast: 6500
        case .goldenHour, .sunset: 5000
        case .dusk: 7000
        }
    }
}
