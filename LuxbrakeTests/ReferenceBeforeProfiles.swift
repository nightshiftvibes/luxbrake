import Foundation

// Frozen, self-contained copy of the exposure math from before the app had
// drone profiles, when the DJI Mini 5 Pro was fixed in the code. The regression
// reference of `ProfileWiringTests`.
// Do not edit: it pins what the app recommended before.
// Copied verbatim inside a namespace; only the localized "No filter" label
// became a plain string.

enum ReferenceBeforeProfiles {
    /// Fixed camera data of the DJI Mini 5 Pro (1" sensor, fixed aperture).
    enum DroneCamera {
        static let name = "DJI Mini 5 Pro"
        static let aperture = 1.8
    }

    enum ColorProfile: String, CaseIterable, Identifiable {
        case normal, hlg, dlogm
        var id: String { rawValue }

        var label: String {
            switch self {
            case .normal: "Normal"
            case .hlg: "HLG"
            case .dlogm: "D-Log M"
            }
        }

        /// Video ISO range per DJI spec sheet.
        var maxISO: Double {
            switch self {
            case .normal: 12800
            case .hlg, .dlogm: 3200
            }
        }

        /// Above this ISO, noise becomes clearly visible – penalised harder.
        var cleanISO: Double { 400 }
    }

    enum FrameRate {
        static let options: [Double] = [24, 25, 30, 48, 50, 60, 100, 120]
    }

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

    struct Recommendation {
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
        /// Shutter denominators in DJI Fly Pro mode (video), read in the field at 25 fps.
        /// No 1/12800, 1/10000, 1/250, 1/125, 1/96, 1/48.
        private static let baseShutterDenominators: [Double] = [
            8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640,
            500, 400, 320, 240, 200, 160, 120, 100, 80, 60, 50, 40, 30, 25,
        ]

        /// Shutter denominators (1/x) selectable at the given frame rate, fastest first.
        /// 1/16000 only from 60 fps on: verified at 60 fps, absent at 25 fps;
        /// assumed (not yet read in the field) for 100 and 120 fps.
        /// The slowest shutter is one frame (1/x ≤ 1/fps).
        static func shutterDenominators(fps: Double) -> [Double] {
            let all = (fps >= 60 ? [16000] : []) + baseShutterDenominators
            return all.filter { $0 >= fps - 1e-9 }
        }
        /// All ISO values in 1/3 stops. The drone shows these in Auto mode,
        /// so the "Drohne" input always offers the full list.
        static let isoSteps: [Double] = [
            100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250, 1600,
            2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800,
        ]
        /// ISO values selectable in manual mode: full stops only on the Mini 5 Pro
        /// (per reviews, as of 2025). Fine-tuning then happens via the shutter.
        static let isoFullStops: [Double] = [100, 200, 400, 800, 1600, 3200, 6400, 12800]
        /// Filters commonly sold for the drone (ND8 … ND256) – used for the "ideal" suggestion.
        static let catalogStops = Array(3...8)
        /// Strengths the user can put into the inventory (ND4 … ND1000).
        static let inventoryStops = Array(2...10)

        static func ndFactor(stops: Int) -> Int {
            stops == 10 ? 1000 : 1 << stops
        }

        static func ndLabel(stops: Int) -> String {
            stops == 0 ? "No filter" : "ND\(ndFactor(stops: stops))"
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
        /// combinations and picks the one with the lowest score.
        static func settings(ev: Double, filterStops: Int, fps: Double, profile: ColorProfile,
                             thirdStopISO: Bool = false) -> ExposureSettings {
            let n2 = DroneCamera.aperture * DroneCamera.aperture
            let evEff = ev - Double(filterStops)
            let target = 1 / (2 * fps)        // 180° rule
            let slowest = 1 / fps             // can't be slower than one frame
            let tExact = n2 / pow(2, evEff)   // correct shutter at ISO 100

            let eps = 1e-9
            let isos = (thirdStopISO ? isoSteps : isoFullStops).filter { $0 <= profile.maxISO }
            let shutters = shutterDenominators(fps: fps).map { 1 / $0 }
                .filter { $0 <= slowest + eps }

            var best: ExposureSettings?
            for iso in isos {              // ascending → ties go to the lower ISO
                for t in shutters {
                    let error = log2((t * iso) / (tExact * 100))
                    let deviation = log2(target / t)

                    var score = max(0, deviation) * 1.0 + max(0, -deviation) * 2.0
                    score += log2(iso / 100) * 0.5 + max(0, log2(iso / profile.cleanISO)) * 1.5
                    score += abs(error) * 4

                    if best == nil || score < best!.score - 1e-9 {
                        best = ExposureSettings(
                            filterStops: filterStops, fps: fps, shutter: t, iso: iso,
                            exposureError: error, shutterDeviation: deviation, score: score
                        )
                    }
                }
            }
            return best!
        }

        // MARK: Recommendation

        static func recommend(ev: Double, ownedStops: [Int], fps: Double, profile: ColorProfile,
                              thirdStopISO: Bool = false) -> Recommendation {
            func best(of stops: [Int]) -> ExposureSettings? {
                stops
                    .map { settings(ev: ev, filterStops: $0, fps: fps, profile: profile, thirdStopISO: thirdStopISO) }
                    // ties → weaker filter
                    .min { ($0.score, $0.filterStops) < ($1.score, $1.filterStops) }
            }
            let ideal = best(of: [0] + Set(catalogStops + ownedStops).sorted())!
            let owned = ownedStops.isEmpty ? nil : best(of: [0] + Set(ownedStops).sorted())
            return Recommendation(ev: ev, ideal: ideal, bestOwned: owned)
        }
    }
}
