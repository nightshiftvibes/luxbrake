import XCTest
@testable import Luxbrake

/// The profile-driven math gives exactly what the math before drone profiles gave
/// (except above ISO 6400 in Normal at 120 fps, which the maker's data sheet rules out),
/// the stored-preference fallbacks, and no trap on a profile without candidates.
final class ProfileWiringTests: XCTestCase {
    private typealias Ref = ReferenceBeforeProfiles

    private let profile = DroneProfile.miniFivePro
    private let evGrid = stride(from: 5.0, through: 18.0, by: 0.5).map { $0 }
    private let inventories: [[Int]] = [[], [3], [3, 5, 7], Array(2...10)]
    private let strengths = Array(0...10)

    private func refColor(_ id: String) throws -> Ref.ColorProfile {
        try XCTUnwrap(Ref.ColorProfile(rawValue: id), "no reference color profile \(id)")
    }

    private func assertSame(_ new: ExposureSettings?, _ old: Ref.ExposureSettings?, _ context: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        guard let new, let old else {
            return XCTAssertTrue(new == nil && old == nil, "nil mismatch – \(context)", file: file, line: line)
        }
        // Exactly equal, field by field (the reference has its own type).
        XCTAssertEqual(new.filterStops, old.filterStops, context, file: file, line: line)
        XCTAssertEqual(new.fps, old.fps, context, file: file, line: line)
        XCTAssertEqual(new.shutter, old.shutter, context, file: file, line: line)
        XCTAssertEqual(new.iso, old.iso, context, file: file, line: line)
        XCTAssertEqual(new.exposureError, old.exposureError, context, file: file, line: line)
        XCTAssertEqual(new.shutterDeviation, old.shutterDeviation, context, file: file, line: line)
        XCTAssertEqual(new.score, old.score, context, file: file, line: line)
    }

    /// The old code allowed ISO 12800 in Normal at 120 fps; the maker's
    /// data sheet ends at 6400 for slow motion. Only where the old result went above 6400 may the new
    /// one differ, and then it stays at or below 6400. True if this was such a case.
    private func assertSameOrCapped(_ new: ExposureSettings?, _ old: Ref.ExposureSettings?,
                                    fps: Double, color: String, _ context: String) -> Bool {
        guard fps == 120, color == "normal", let old, old.iso > 6400 else {
            assertSame(new, old, context)
            return false
        }
        XCTAssertLessThanOrEqual(new?.iso ?? .infinity, 6400, context)
        return true
    }

    // MARK: Regression against the math before profiles

    /// EV 5…18 (0.5) × every fps of the profile × every color profile ×
    /// thirdStopISO; `settings` for every strength 0…10 and `recommend` for
    /// inventories [], [3], [3,5,7], [2…10]. All exactly equal.
    func testMatchesTheMathBeforeProfilesOnFullGrid() throws {
        let fpsList = profile.video.frameRates.map(\.fps)
        XCTAssertEqual(fpsList, [24, 25, 30, 48, 50, 60, 120])
        var settingsCount = 0, recommendCount = 0, cappedCount = 0
        for ev in evGrid {
            for fps in fpsList {
                for color in profile.video.colorProfiles {
                    let old = try refColor(color.id)
                    for third in [false, true] {
                        let context = "EV \(ev), \(fps) fps, \(color.id), thirdStopISO \(third)"
                        for stops in strengths {
                            if assertSameOrCapped(
                                Exposure.settings(ev: ev, filterStops: stops, fps: fps, profile: profile,
                                                  colorProfileID: color.id, aperture: 1.8,
                                                  thirdStopISO: third),
                                Ref.Exposure.settings(ev: ev, filterStops: stops, fps: fps,
                                                      profile: old, thirdStopISO: third),
                                fps: fps, color: color.id, "\(context), ND stops \(stops)") { cappedCount += 1 }
                            settingsCount += 1
                        }
                        for owned in inventories {
                            let new = Exposure.recommend(
                                ev: ev, ownedStops: owned, fps: fps, profile: profile,
                                colorProfileID: color.id, aperture: 1.8, thirdStopISO: third)
                            let ref = Ref.Exposure.recommend(ev: ev, ownedStops: owned, fps: fps,
                                                             profile: old, thirdStopISO: third)
                            let where_ = "\(context), owned \(owned)"
                            XCTAssertEqual(new?.ev, ref.ev, where_)
                            _ = assertSameOrCapped(new?.ideal, ref.ideal, fps: fps, color: color.id,
                                                   "ideal – \(where_)")
                            _ = assertSameOrCapped(new?.bestOwned, ref.bestOwned, fps: fps, color: color.id,
                                                   "bestOwned – \(where_)")
                            recommendCount += 1
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(cappedCount, 0, "the exception is exercised")
        XCTAssertEqual(settingsCount, 27 * 7 * 3 * 2 * 11)   // 12474
        XCTAssertEqual(recommendCount, 27 * 7 * 3 * 2 * 4)   // 4536
    }

    func testAutoISOStepsMatchTheMathBeforeProfiles() {
        XCTAssertEqual(Exposure.autoISOSteps(profile.video), Ref.Exposure.isoSteps)
    }

    // MARK: No trap

    /// A hand-built, unvalidated profile without any ISO candidate gives nil.
    func testNoCandidateGivesNilInsteadOfTrap() {
        var broken = DroneProfile.miniFiveProFallback
        // Neither a full nor a third stop between 130 and 150.
        broken.video.colorProfiles[0].isoMin = 130
        broken.video.colorProfiles[0].isoMax = 150
        XCTAssertThrowsError(try broken.validate())
        for third in [false, true] {
            XCTAssertNil(Exposure.settings(ev: 12, filterStops: 0, fps: 25, profile: broken,
                                           colorProfileID: "normal", aperture: 1.8,
                                           thirdStopISO: third))
        }
        XCTAssertNil(Exposure.recommend(ev: 12, ownedStops: [3], fps: 25, profile: broken,
                                        colorProfileID: "normal", aperture: 1.8))

        var noShutters = DroneProfile.miniFiveProFallback
        noShutters.video.frameRates[1].shutters = SourcedValues(values: [], source: .user)
        XCTAssertNil(Exposure.recommend(ev: 12, ownedStops: [], fps: 25, profile: noShutters,
                                        colorProfileID: "normal", aperture: 1.8))
        // Unknown fps or color profile id: no candidate either.
        XCTAssertNil(Exposure.recommend(ev: 12, ownedStops: [], fps: 100, profile: profile,
                                        colorProfileID: "normal", aperture: 1.8))
        XCTAssertNil(Exposure.recommend(ev: 12, ownedStops: [], fps: 25, profile: profile,
                                        colorProfileID: "cinelike", aperture: 1.8))
    }

    // MARK: Stored preferences fallback

    func testFPSFallsBackToNearestOfferedTieLower() {
        let video = profile.video
        XCTAssertEqual(video.resolvedFPS(25), 25)
        XCTAssertEqual(video.resolvedFPS(100), 120, "100 fps was removed; nearest is 120")
        XCTAssertEqual(video.resolvedFPS(90), 60, "tie between 60 and 120 → lower")
        XCTAssertEqual(video.resolvedFPS(27.5), 25, "tie between 25 and 30 → lower")
        XCTAssertEqual(video.resolvedFPS(0), 24)
        XCTAssertEqual(video.resolvedFPS(240), 120)
    }

    func testColorProfileFallsBackToFirst() {
        XCTAssertEqual(profile.video.resolvedColorProfile(id: "hlg")?.id, "hlg")
        XCTAssertEqual(profile.video.resolvedColorProfile(id: "cinelike")?.id, "normal")
        XCTAssertEqual(profile.video.resolvedColorProfile(id: "")?.id, "normal")
    }

    func testApertureFallsBackToFirst() throws {
        XCTAssertEqual(profile.video.resolvedAperture(0), 1.8, "nothing stored")
        XCTAssertEqual(profile.video.resolvedAperture(2.8), 1.8)
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "profile-v1", withExtension: "json"))
        let variable = try DroneProfile.decode(from: Data(contentsOf: url)).video
        XCTAssertEqual(variable.resolvedAperture(5.6), 5.6)
        XCTAssertEqual(variable.resolvedAperture(1.8), 2.8)
    }

    /// The aperture parameter is used: two stops more light at f/0.9 than f/1.8.
    func testApertureParameterShiftsExposure() throws {
        let wide = try XCTUnwrap(Exposure.settings(ev: 12, filterStops: 0, fps: 25, profile: profile,
                                                   colorProfileID: "normal", aperture: 0.9))
        let base = try XCTUnwrap(Exposure.settings(ev: 14, filterStops: 0, fps: 25, profile: profile,
                                                   colorProfileID: "normal", aperture: 1.8))
        XCTAssertEqual(wide.shutter, base.shutter)
        XCTAssertEqual(wide.iso, base.iso)
        XCTAssertEqual(wide.exposureError, base.exposureError, accuracy: 1e-9)
    }
}
