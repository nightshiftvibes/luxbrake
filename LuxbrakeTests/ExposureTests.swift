import XCTest
@testable import Luxbrake

/// The Mini 5 Pro's color profiles under test-local names (the app reads them
/// from the drone profile).
private enum ColorProfile: String, CaseIterable { case normal, hlg, dlogm }

/// Shims: the tests pin the Mini 5 Pro at f/1.8, its only aperture.
private extension Exposure {
    static func settings(ev: Double, filterStops: Int, fps: Double, profile: ColorProfile,
                         thirdStopISO: Bool = false) -> ExposureSettings {
        settings(ev: ev, filterStops: filterStops, fps: fps, profile: DroneProfile.miniFivePro,
                 colorProfileID: profile.rawValue, aperture: 1.8, thirdStopISO: thirdStopISO)!
    }

    static func recommend(ev: Double, ownedStops: [Int], fps: Double, profile: ColorProfile,
                          thirdStopISO: Bool = false) -> Recommendation {
        recommend(ev: ev, ownedStops: ownedStops, fps: fps, profile: DroneProfile.miniFivePro,
                  colorProfileID: profile.rawValue, aperture: 1.8, thirdStopISO: thirdStopISO)!
    }
}

/// Pins the exposure math so refactors (localization, drone profiles)
/// cannot silently change recommendations.
final class ExposureTests: XCTestCase {
    private let evGrid = stride(from: 5.0, through: 17.0, by: 0.5).map { $0 }
    private let fpsGrid: [Double] = [24, 25, 30, 48, 50, 60, 120]  // no 100 fps on this drone
    /// Every strength a result can carry: no filter, catalog and inventory.
    private var allStrengths: [Int] {
        Array(Set([0] + Exposure.catalogStops + Exposure.inventoryStops)).sorted()
    }
    private let tolerance = 1e-9

    // Camera limits pinned as literals (DJI Mini 5 Pro, read in DJI Fly and the maker's data sheet),
    // so a refactor of the production constants cannot move them unnoticed.
    private let isoFullStops: [Double] = [100, 200, 400, 800, 1600, 3200, 6400, 12800]
    /// At 120 fps the maker's data sheet ends at ISO 6400 in Normal.
    private func maxISO(_ profile: ColorProfile, fps: Double) -> Double {
        switch profile {
        case .normal: fps == 120 ? 6400 : 12800
        case .hlg, .dlogm: 3200
        }
    }
    /// 1/16000 from 60 fps on, otherwise 1/8000.
    private func fastestShutter(fps: Double) -> Double { fps >= 60 ? 1.0 / 16000 : 1.0 / 8000 }
    /// Slowest offered shutter: one frame, except 24 and 48 fps, where DJI Fly has
    /// no 1/24 or 1/48 and the next faster value is 1/25 or 1/50.
    private func slowestShutter(fps: Double) -> Double {
        switch fps {
        case 24: 1.0 / 25
        case 48: 1.0 / 50
        default: 1 / fps
        }
    }
    /// Shutters DJI Fly does not offer; earlier versions recommended them.
    private let nonexistentDenominators: [Double] = [125, 250, 96, 48, 10000, 12800]

    /// Visits every grid point: EV × fps × profile × thirdStopISO.
    private func forEachGridPoint(_ body: (Double, Double, ColorProfile, Bool) -> Void) {
        for ev in evGrid {
            for fps in fpsGrid {
                for profile in ColorProfile.allCases {
                    for third in [false, true] {
                        body(ev, fps, profile, third)
                    }
                }
            }
        }
    }

    private func describe(_ ev: Double, _ fps: Double, _ p: ColorProfile, _ third: Bool,
                          _ s: ExposureSettings) -> String {
        "EV \(ev), \(fps) fps, \(p), thirdStopISO \(third), filter \(s.filterStops): "
            + "shutter \(s.shutter), ISO \(s.iso), error \(s.exposureError)"
    }

    // MARK: Known case

    /// Field session: EV 15, 25 fps, Normal, no inventory → ND256, 1/40, ISO 100.
    func testKnownFieldCase() {
        let rec = Exposure.recommend(ev: 15, ownedStops: [], fps: 25, profile: .normal,
                                     thirdStopISO: false)
        XCTAssertEqual(rec.ideal.filterStops, 8)
        XCTAssertEqual(rec.ideal.shutter, 1.0 / 40, accuracy: tolerance)
        XCTAssertEqual(rec.ideal.iso, 100)
        XCTAssertEqual(Exposure.shutterLabel(rec.ideal.shutter), "1/40")
        XCTAssertEqual(rec.ideal.filterLabel, "ND256")
        XCTAssertNil(rec.bestOwned)
    }

    // MARK: Invariants over the grid

    /// Shutter never slower than one frame, ISO within the profile, full stops in manual mode.
    func testShutterAndISOLimits() {
        forEachGridPoint { ev, fps, profile, third in
            let rec = Exposure.recommend(ev: ev, ownedStops: [], fps: fps, profile: profile,
                                         thirdStopISO: third)
            let results = [rec.ideal] + allStrengths.map {
                Exposure.settings(ev: ev, filterStops: $0, fps: fps, profile: profile,
                                  thirdStopISO: third)
            }
            for s in results {
                let where_ = describe(ev, fps, profile, third, s)
                XCTAssertLessThanOrEqual(s.shutter, 1 / fps + tolerance, "shutter > 1/fps – \(where_)")
                XCTAssertLessThanOrEqual(s.iso, maxISO(profile, fps: fps), "ISO > maxISO – \(where_)")
                if !third {
                    XCTAssertTrue(isoFullStops.contains(s.iso),
                                  "ISO not a full stop – \(where_)")
                }
            }
        }
    }

    /// `exposureError` agrees with the light value of the chosen settings.
    func testExposureErrorMatchesEV100() {
        forEachGridPoint { ev, fps, profile, third in
            for stops in allStrengths {
                let s = Exposure.settings(ev: ev, filterStops: stops, fps: fps, profile: profile,
                                          thirdStopISO: third)
                let expected = (ev - Double(stops))
                    - Exposure.ev100(aperture: 1.8, shutter: s.shutter, iso: s.iso)
                XCTAssertEqual(s.exposureError, expected, accuracy: 1e-6,
                               describe(ev, fps, profile, third, s))
            }
        }
    }

    /// The ideal recommendation is always within ±0.5 EV of correct exposure,
    /// and the observed maximum (0.162 EV) does not grow.
    func testIdealExposureErrorWithinHalfStop() {
        var maxError = 0.0
        forEachGridPoint { ev, fps, profile, third in
            let s = Exposure.recommend(ev: ev, ownedStops: [], fps: fps, profile: profile,
                                       thirdStopISO: third).ideal
            maxError = max(maxError, abs(s.exposureError))
            XCTAssertLessThanOrEqual(abs(s.exposureError), 0.5,
                                     describe(ev, fps, profile, third, s))
        }
        print("Max |exposureError| of ideal over grid: \(maxError) EV")
        XCTAssertLessThanOrEqual(maxError, 0.20, "observed maximum of ideal grew")
    }

    /// Per-filter settings stay within ±0.5 EV unless the camera is at a hard limit:
    /// too dark only at max ISO and slowest offered shutter, too bright only at
    /// ISO 100 and fastest shutter. A strong filter in dim light cannot do better,
    /// so the literal "ISO > 100 or not strongest" rule does not apply to `settings`.
    func testSettingsExposureErrorWithinHalfStopUnlessAtLimit() {
        var maxInRange = 0.0
        forEachGridPoint { ev, fps, profile, third in
            for stops in allStrengths {
                let s = Exposure.settings(ev: ev, filterStops: stops, fps: fps, profile: profile,
                                          thirdStopISO: third)
                let where_ = describe(ev, fps, profile, third, s)
                if s.exposureError < -0.5 {
                    XCTAssertEqual(s.iso, maxISO(profile, fps: fps), "underexposed below max ISO – \(where_)")
                    XCTAssertEqual(s.shutter, slowestShutter(fps: fps), accuracy: tolerance,
                                   "underexposed with a shutter faster than the slowest offered – \(where_)")
                } else if s.exposureError > 0.5 {
                    XCTAssertEqual(s.iso, 100, "overexposed above ISO 100 – \(where_)")
                    XCTAssertEqual(s.shutter, fastestShutter(fps: fps), accuracy: 1e-12,
                                   "overexposed with a shutter slower than the fastest – \(where_)")
                } else {
                    maxInRange = max(maxInRange, abs(s.exposureError))
                }
            }
        }
        print("Max |exposureError| of settings within camera limits: \(maxInRange) EV")
        XCTAssertLessThanOrEqual(maxInRange, 0.35, "observed maximum of settings grew")
    }

    /// Brighter scene never needs a weaker ideal filter.
    func testIdealFilterMonotonicInEV() {
        for fps in fpsGrid {
            for profile in ColorProfile.allCases {
                for third in [false, true] {
                    var previous = Int.min
                    for ev in evGrid {
                        let stops = Exposure.recommend(ev: ev, ownedStops: [], fps: fps,
                                                       profile: profile, thirdStopISO: third)
                            .ideal.filterStops
                        XCTAssertGreaterThanOrEqual(
                            stops, previous,
                            "filter drops at EV \(ev), \(fps) fps, \(profile), thirdStopISO \(third)")
                        previous = stops
                    }
                }
            }
        }
    }

    // MARK: Shutter speeds the drone offers

    func testShutterDenominatorsMatchFieldValues() {
        let at25: [Double] = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800,
                              640, 500, 400, 320, 240, 200, 160, 120, 100, 80, 60, 50, 40, 30, 25]
        let at60: [Double] = [16000, 8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000,
                              800, 640, 500, 400, 320, 240, 200, 160, 120, 100, 80, 60]
        let at120: [Double] = [16000, 8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000,
                               800, 640, 500, 400, 320, 240, 200, 160, 120]
        XCTAssertEqual(at25.count, 26)
        XCTAssertEqual(at60.count, 23)
        XCTAssertEqual(at120.count, 20) // 16000 … 120 of the field list
        XCTAssertEqual(DroneProfile.miniFivePro.video.shutterDenominators(fps: 25), at25)
        XCTAssertEqual(DroneProfile.miniFivePro.video.shutterDenominators(fps: 60), at60)
        XCTAssertEqual(DroneProfile.miniFivePro.video.shutterDenominators(fps: 24), at25, "no 1/24 or 1/48 at 24 fps")
        XCTAssertEqual(DroneProfile.miniFivePro.video.shutterDenominators(fps: 120), at120)
    }

    /// Every recommended shutter is one the drone offers at that frame rate.
    func testRecommendedShuttersExistOnDrone() {
        let inventory = [2, 3, 6, 10]
        forEachGridPoint { ev, fps, profile, third in
            let offered = DroneProfile.miniFivePro.video.shutterDenominators(fps: fps)
            let rec = Exposure.recommend(ev: ev, ownedStops: inventory, fps: fps,
                                         profile: profile, thirdStopISO: third)
            var results = [rec.ideal] + allStrengths.map {
                Exposure.settings(ev: ev, filterStops: $0, fps: fps, profile: profile,
                                  thirdStopISO: third)
            }
            if let owned = rec.bestOwned { results.append(owned) } else { XCTFail("bestOwned nil") }
            for s in results {
                let den = (1 / s.shutter).rounded()
                let where_ = describe(ev, fps, profile, third, s)
                XCTAssertTrue(offered.contains(den), "1/\(Int(den)) not offered – \(where_)")
                XCTAssertFalse(nonexistentDenominators.contains(den),
                               "1/\(Int(den)) does not exist – \(where_)")
            }
        }
    }

    // MARK: Inventory

    func testEmptyInventoryHasNoBestOwned() {
        forEachGridPoint { ev, fps, profile, third in
            let rec = Exposure.recommend(ev: ev, ownedStops: [], fps: fps, profile: profile,
                                         thirdStopISO: third)
            XCTAssertNil(rec.bestOwned)
            XCTAssertFalse(rec.ownsIdeal)
        }
    }

    func testBestOwnedUsesOnlyOwnedStrengthsOrNoFilter() {
        let inventories: [[Int]] = [[2], [3], [6], [10], [3, 6], [4, 8, 10], [2, 5, 7], [9, 10]]
        for owned in inventories {
            forEachGridPoint { ev, fps, profile, third in
                let rec = Exposure.recommend(ev: ev, ownedStops: owned, fps: fps,
                                             profile: profile, thirdStopISO: third)
                guard let best = rec.bestOwned else {
                    return XCTFail("bestOwned nil for inventory \(owned)")
                }
                XCTAssertTrue(best.filterStops == 0 || owned.contains(best.filterStops),
                              "bestOwned ND stops \(best.filterStops) not in \(owned) at EV \(ev)")
            }
        }
    }

    func testOwningIdealStrengthMeansOwnsIdeal() {
        forEachGridPoint { ev, fps, profile, third in
            let ideal = Exposure.recommend(ev: ev, ownedStops: [], fps: fps, profile: profile,
                                           thirdStopISO: third).ideal
            for owned in [[ideal.filterStops], [ideal.filterStops, 2, 10]] {
                let rec = Exposure.recommend(ev: ev, ownedStops: owned, fps: fps,
                                             profile: profile, thirdStopISO: third)
                XCTAssertTrue(rec.ownsIdeal,
                              "inventory \(owned) contains ideal \(ideal.filterStops) at EV \(ev), \(fps) fps, \(profile)")
                XCTAssertEqual(rec.bestOwned, rec.ideal)
            }
        }
    }

    // MARK: Labels & light value

    func testNDLabels() {
        // Localized text: the label is the catalog key, and the built app
        // (Bundle.main, the test host) has the German entry. Reading each
        // language bundle directly keeps this independent of the simulator
        // language.
        XCTAssertEqual(Exposure.ndLabel(stops: 0), String(localized: "No filter"))
        XCTAssertEqual(localized("No filter", language: "de"), "Kein Filter")
        XCTAssertEqual(localized("No filter", language: "en"), "No filter")
        XCTAssertEqual(Exposure.ndLabel(stops: 3), "ND8")
        XCTAssertEqual(Exposure.ndLabel(stops: 10), "ND1000")
    }

    private func localized(_ key: String, language: String) -> String? {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return nil }
        // A missing entry comes back as the key itself. English is the
        // source language, so its table holds only the few texts that differ
        // from their key and "en" returns the key here; the "de" check is the
        // one that proves the catalog entry exists.
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    func testShutterLabels() {
        XCTAssertEqual(Exposure.shutterLabel(1.0 / 40), "1/40")
        XCTAssertEqual(Exposure.shutterLabel(2), "2s")
    }

    func testEV100() {
        XCTAssertEqual(Exposure.ev100(aperture: 1.8, shutter: 1.0 / 40, iso: 100),
                       log2(3.24 * 40), accuracy: 1e-12)
        XCTAssertEqual(Exposure.ev100(aperture: 1.8, shutter: 1.0 / 40, iso: 100), 7.018,
                       accuracy: 0.01)
    }
}
