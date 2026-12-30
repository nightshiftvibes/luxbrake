import XCTest
@testable import Luxbrake

/// What the result card says, with the real drone profiles.
final class ResultVerdictTests: XCTestCase {
    private func recommend(_ ev: Double, owned: [Int], fps: Double, drone: String = "dji-mini-5-pro",
                           color: String = "normal", aperture: Double = 1.8,
                           thirdStopISO: Bool = false) throws -> Recommendation {
        try XCTUnwrap(Exposure.recommend(ev: ev, ownedStops: owned, fps: fps,
                                         profile: try DroneProfile.loadBundled(id: drone),
                                         colorProfileID: color, aperture: aperture,
                                         thirdStopISO: thirdStopISO))
    }

    private func verdict(_ recommendation: Recommendation) throws -> ResultVerdict {
        try XCTUnwrap(ResultVerdict.owned(recommendation))
    }

    /// Mavic 3 Classic, f/11, 120 fps, D-Log, only ND8: 1.8 EV too dark, but no filter is still the best.
    func testTooDarkIsNotIdealAndWarns() throws {
        let rec = try recommend(ScenePreset.dusk.ev, owned: [3], fps: 120, drone: "dji-mavic-3-classic",
                                color: "dlog", aperture: 11)
        let card = try verdict(rec)
        XCTAssertNil(card.badge)
        XCTAssertFalse(card.isGood)
        XCTAssertEqual(card.headline, .noFilterNeeded)
        XCTAssertNil(card.comparison)
        let error = try XCTUnwrap(rec.bestOwned?.exposureError)
        XCTAssertEqual(error, -1.8, accuracy: 0.05)
        XCTAssertEqual(card.hints, [.shutterSlower, .noise(iso: 1600), .notEnoughLight(ev: -error)])
        XCTAssertTrue(card.hints.allSatisfy(\.isWarning))
        // The card without owned filters warns about the same.
        XCTAssertEqual(ResultVerdict.bestCase(rec).hints, card.hints)
    }

    func testNightIsTooDarkWithEveryFilterSet() throws {
        let rec = try recommend(-2, owned: [3, 5, 7], fps: 25)
        let card = try verdict(rec)
        XCTAssertFalse(card.isGood)
        XCTAssertNil(card.badge)
        XCTAssertEqual(card.headline, .noFilterNeeded)
        let error = try XCTUnwrap(rec.bestOwned?.exposureError)
        XCTAssertEqual(error, -1.3, accuracy: 0.05)
        XCTAssertEqual(card.hints, [.shutterSlower, .noise(iso: 12800), .notEnoughLight(ev: -error)])
    }

    /// Only ND64 at sunset: no filter is the best choice, although ND8 would be ideal.
    func testOwnedFilterTooStrongForTheLight() throws {
        let rec = try recommend(ScenePreset.sunset.ev, owned: [6], fps: 60)
        XCTAssertEqual(rec.ideal.filterStops, 3)
        XCTAssertEqual(Exposure.shutterLabel(rec.ideal.shutter), "1/160")
        let card = try verdict(rec)
        XCTAssertEqual(card.badge, .compromise)
        XCTAssertEqual(card.headline, .noFilter)
        XCTAssertEqual(card.comparison, .noneFits)
        XCTAssertEqual(card.hints, [.shutterFaster(stops: try XCTUnwrap(rec.bestOwned?.shutterDeviation))])
    }

    func testOnlyND1000UnderAnOvercastSky() throws {
        let rec = try recommend(12, owned: [10], fps: 25)
        let card = try verdict(rec)
        XCTAssertEqual(card.badge, .compromise)
        XCTAssertEqual(card.headline, .noFilter)
        XCTAssertEqual(card.comparison, .noneFits)
        XCTAssertEqual(card.hints.filter(\.isWarning).count, 1)
    }

    func testGoodFitKeepsItsSealAndHidesMildHints() throws {
        let rec = try recommend(15, owned: [3, 5, 7], fps: 25)
        XCTAssertGreaterThan(try XCTUnwrap(rec.bestOwned?.shutterDeviation), 0.3, "there is a mild hint to hide")
        XCTAssertEqual(try verdict(rec), ResultVerdict(badge: .goodFit, headline: .filter(stops: 7),
                                                       comparison: .barelyVisible, hints: []))
    }

    func testSnowIsACompromiseOneStopTooWeak() throws {
        let rec = try recommend(16, owned: [3, 5, 7], fps: 24)
        let card = try verdict(rec)
        XCTAssertEqual(card.badge, .compromise)
        XCTAssertEqual(card.headline, .filter(stops: 7))
        XCTAssertEqual(card.comparison, .tooWeak(stops: 1))
        XCTAssertEqual(card.hints, [.shutterFaster(stops: try XCTUnwrap(rec.bestOwned?.shutterDeviation))])
    }

    /// The scores are close, but only the owned option looks choppy: no "Good fit".
    func testWarningTheIdealFilterLacksIsACompromise() throws {
        let rec = try recommend(9, owned: [5], fps: 24)
        XCTAssertTrue(rec.ownedIsGoodEnough)
        XCTAssertEqual(rec.ideal.filterStops, 3)
        let card = try verdict(rec)
        XCTAssertEqual(card.badge, .compromise)
        XCTAssertEqual(card.headline, .noFilter)
        XCTAssertEqual(card.comparison, .noneFits)
        XCTAssertEqual(card.hints, [.shutterFaster(stops: try XCTUnwrap(rec.bestOwned?.shutterDeviation))])
    }

    /// ISO 500 against 400: only just above the limit, but the ideal filter needs no such warning.
    func testNoiseTheIdealFilterLacksIsACompromise() throws {
        let rec = try recommend(13, owned: [7], fps: 24, drone: "dji-mavic-3-classic", color: "dlog",
                                aperture: 2.8, thirdStopISO: true)
        XCTAssertTrue(rec.ownedIsGoodEnough)
        XCTAssertEqual(rec.bestOwned?.iso, 500)
        XCTAssertEqual(rec.ideal.iso, 400)
        let card = try verdict(rec)
        XCTAssertEqual(card.badge, .compromise)
        XCTAssertEqual(card.headline, .filter(stops: 7))
        XCTAssertEqual(card.comparison, .tooStrong(stops: 7 - rec.ideal.filterStops))
        XCTAssertTrue(card.hints.contains(.noise(iso: 500)))
    }

    func testNoOwnedFiltersHasNoOwnedVerdict() throws {
        let rec = try recommend(15, owned: [], fps: 25)
        XCTAssertNil(ResultVerdict.owned(rec))
        XCTAssertEqual(ResultVerdict.bestCase(rec).headline, .filter(stops: 8))
    }

    /// Without owned filters the card calls the filter ideal only when it meets the exposure.
    func testTheBestCaseIsOnlyIdealWhenItMeetsTheExposure() throws {
        let night = try recommend(-2, owned: [], fps: 25)
        XCTAssertEqual(night.ideal.exposureError, -1.3, accuracy: 0.05)
        XCTAssertFalse(ResultVerdict.bestCase(night).meetsExposure)
        XCTAssertEqual(ResultVerdict.bestCase(night).bestCaseHeading, .bestPossible)
        let day = ResultVerdict.bestCase(try recommend(15, owned: [], fps: 25))
        XCTAssertTrue(day.meetsExposure)
        XCTAssertEqual(day.bestCaseHeading, .ideal)
    }

    func testTheBestCaseIsNotIdealWhenItIsTooBright() throws {
        let glare = try recommend(24.66, owned: [], fps: 25)
        XCTAssertEqual(glare.ideal.filterStops, 8)
        XCTAssertEqual(Exposure.shutterLabel(glare.ideal.shutter), "1/8000")
        XCTAssertEqual(glare.ideal.iso, 100)
        XCTAssertEqual(glare.ideal.exposureError, 2, accuracy: 0.05)
        let card = ResultVerdict.bestCase(glare)
        XCTAssertTrue(card.hints.contains(.tooBright(ev: glare.ideal.exposureError)))
        XCTAssertFalse(card.meetsExposure)
        XCTAssertEqual(card.bestCaseHeading, .bestPossible)
    }

    func testTheHeadingOfAMissedExposure() throws {
        XCTAssertEqual(ResultVerdict.BestCaseHeading.ideal.text.key, "Best case")
        XCTAssertEqual(ResultVerdict.BestCaseHeading.bestPossible.text.key, "Best case (exposure missed)")
        for (language, met, missed) in [("en", "Best case", "Best case"), ("de", "Idealer Filter", "Bestmöglicher Filter")] {
            let bundle = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            XCTAssertEqual(bundle.localizedString(forKey: "Best case", value: nil, table: nil), met)
            XCTAssertEqual(bundle.localizedString(forKey: "Best case (exposure missed)", value: nil, table: nil), missed)
        }
    }

    private func kinds(_ hints: [ResultVerdict.Hint]) -> Set<String> {
        Set(hints.filter(\.isWarning).map {
            switch $0 {
            case .shutterFaster: "choppy"
            case .shutterSlower: "blurry"
            case .noise: "noise"
            case .tooDark, .notEnoughLight: "dark"
            case .tooBright: "bright"
            }
        })
    }

    /// Whatever the light: a visible exposure error is never green and always has its warning,
    /// a green card shows warnings only, and "barely visible" never stands next to a warning
    /// that the ideal filter does not have.
    func testEveryBuiltInDroneAndLight() throws {
        var compared = 0
        for drone in DroneProfile.builtIn {
            let video = drone.video
            for rate in video.frameRates {
                for color in video.colorProfiles {
                    for ev in stride(from: -4.0, through: 18, by: 1) {
                        for owned in [[2], [3], [5], [6], [7], [10], [3, 5, 7]] { for third in [false, true] {
                            guard let rec = Exposure.recommend(
                                ev: ev, ownedStops: owned, fps: rate.fps, profile: drone,
                                colorProfileID: color.id, aperture: video.aperture.values[0],
                                thirdStopISO: third),
                                let option = rec.bestOwned, let card = ResultVerdict.owned(rec)
                            else { return XCTFail("no result for \(drone.id)") }
                            let place = "\(drone.id) \(rate.fps) \(color.id) EV \(ev) \(owned) \(third)"
                            let off = abs(option.exposureError) > 0.4
                            let exposureHints = card.hints.filter {
                                switch $0 {
                                case .tooDark, .notEnoughLight, .tooBright: true
                                default: false
                                }
                            }
                            XCTAssertEqual(exposureHints.count, off ? 1 : 0, place)
                            if off { XCTAssertFalse(card.isGood, place) }
                            if card.isGood { XCTAssertTrue(card.hints.allSatisfy(\.isWarning), place) }
                            if option.filterStops == 0, rec.ideal.filterStops > 0 {
                                XCTAssertEqual(card.headline, .noFilter, place)
                            }
                            if card.comparison == .barelyVisible {
                                compared += 1
                                XCTAssertTrue(kinds(card.hints).isSubset(of: kinds(ResultVerdict.bestCase(rec).hints)), place)
                            }
                        } }
                    }
                }
            }
        }
        XCTAssertGreaterThan(compared, 0, "the grid holds good fits")
    }
}
