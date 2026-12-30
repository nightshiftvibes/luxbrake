import XCTest
@testable import Luxbrake

/// The built-in drone profiles. The table is typed from the makers' data sheets and
/// readings, not copied from the JSON files, so that it finds typing errors in them.
final class BuiltInProfilesTests: XCTestCase {
    private struct Expected {
        var id: String
        var name: String
        var apertures: [Double]
        /// "id|name|kind|isoMin-isoMax"; the Meter tab shows the name.
        var colors: [String]
        var fps: [Double]
        var caps: [Double: Double] = [:]
        /// Nil when the maker has no ND set.
        var ndStops: [Int]?
        /// Every source that is not `official`.
        var otherSources: Set<String> = ["isoManualSteps assumed", "shutters assumed"]
    }

    private static let fromF2: [Double] = [2, 2.2, 2.5, 2.8, 3.2, 3.5, 4, 4.5, 5, 5.6, 6.3, 7.1, 8, 9, 10, 11]
    private static let fromF28: [Double] = [2.8, 3.2, 3.5, 4, 4.5, 5, 5.6, 6.3, 7.1, 8, 9, 10, 11]
    private static let variable: Set<String> = ["aperture assumed", "isoManualSteps assumed", "shutters assumed"]

    /// In picker order.
    private let table: [Expected] = [
        Expected(id: "dji-mini-5-pro", name: "DJI Mini 5 Pro", apertures: [1.8],
                 colors: ["normal|Normal|standard|100-12800", "hlg|HLG|hdr|100-3200", "dlogm|D-Log M|log|100-3200"],
                 fps: [24, 25, 30, 48, 50, 60, 120], caps: [120: 6400], ndStops: [3, 5, 7],
                 otherSources: ["isoManualSteps field", "shutters field",
                                "25 fps field", "60 fps field", "120 fps assumed"]),
        Expected(id: "dji-mini-4-pro", name: "DJI Mini 4 Pro", apertures: [1.7],
                 colors: ["normal|Normal|standard|100-6400", "hlg|HLG|hdr|100-1600", "dlogm|D-Log M|log|100-1600"],
                 fps: [24, 25, 30, 48, 50, 60, 100], ndStops: [4, 6, 8]),
        Expected(id: "dji-mini-3-pro", name: "DJI Mini 3 Pro", apertures: [1.7],
                 colors: ["normal|Normal|standard|100-6400", "dcinelike|D-Cinelike|flat|100-6400"],
                 fps: [24, 25, 30, 48, 50, 60, 120], ndStops: [4, 6, 8],
                 otherSources: ["isoManualSteps assumed", "shutters assumed", "dcinelike assumed"]),
        Expected(id: "dji-mini-3", name: "DJI Mini 3", apertures: [1.7],
                 colors: ["normal|Normal|standard|100-3200"],
                 fps: [24, 25, 30, 48, 50, 60], ndStops: nil),
        Expected(id: "dji-air-3s", name: "DJI Air 3S", apertures: [1.8],
                 colors: ["normal|Normal|standard|100-12800", "hlg|HLG|hdr|100-3200", "dlogm|D-Log M|log|100-3200"],
                 fps: [24, 25, 30, 48, 50, 60, 120], caps: [120: 6400], ndStops: [3, 5, 7]),
        Expected(id: "dji-air-3", name: "DJI Air 3", apertures: [1.7],
                 colors: ["normal|Normal|standard|100-6400", "hlg|HLG|hdr|100-1600", "dlogm|D-Log M|log|100-1600"],
                 fps: [24, 25, 30, 48, 50, 60, 100], ndStops: [3, 4, 5, 6]),
        Expected(id: "dji-mavic-4-pro", name: "DJI Mavic 4 Pro", apertures: fromF2,
                 colors: ["normal|Normal|standard|100-12800", "hlg|HLG|hdr|100-6400", "dlogm|D-Log M|log|100-6400",
                          "dlog|D-Log|log|400-6400"],
                 // One cap for all color profiles: the lowest slow-motion maximum.
                 fps: [24, 25, 30, 48, 50, 60, 120], caps: [120: 3200], ndStops: [3, 4, 5, 6],
                 otherSources: variable),
        Expected(id: "dji-mavic-3-pro", name: "DJI Mavic 3 Pro", apertures: fromF28,
                 colors: ["normal|Normal|standard|100-6400", "hlg|HLG|hdr|100-1600", "dlogm|D-Log M|log|100-1600",
                          "dlog|D-Log|log|400-1600"],
                 fps: [24, 25, 30, 48, 50, 60, 120], ndStops: [3, 4, 5, 6], otherSources: variable),
        Expected(id: "dji-mavic-3-classic", name: "DJI Mavic 3 Classic", apertures: fromF28,
                 colors: ["normal|Normal|standard|100-6400", "hlg|HLG|hdr|100-1600", "dlogm|D-Log M|log|100-1600",
                          "dlog|D-Log|log|400-1600"],
                 fps: [24, 25, 30, 48, 50, 60, 120], ndStops: [3, 4, 5, 6], otherSources: variable),
        Expected(id: "dji-flip", name: "DJI Flip", apertures: [1.7],
                 colors: ["normal|Normal|standard|100-6400", "dlogm|D-Log M|log|100-1600"],
                 fps: [24, 25, 30, 48, 50, 60, 100], ndStops: [4, 6, 8]),
    ]

    private func otherSources(_ video: DroneProfile.Video) -> Set<String> {
        var all: [(String, ProfileSource)] = [
            ("aperture", video.aperture.source),
            ("isoManualSteps", video.isoManualSteps.source),
            ("shutters", video.shutters.source),
        ]
        if let nd = video.ndSetStops { all.append(("ndSetStops", nd.source)) }
        all += video.colorProfiles.map { ($0.id, $0.source) }
        all += video.frameRates.map { ("\(Int($0.fps)) fps", $0.source) }
        return Set(all.filter { $0.1 != .official }.map { "\($0.0) \($0.1.rawString)" })
    }

    /// Loads through the throwing loader, so a broken file fails here by name
    /// instead of hitting the debug assertion in `builtIn`.
    func testEveryBuiltInLoadsWithUniqueIDAndName() {
        var names = Set<String>()
        for id in DroneProfile.builtInIDs {
            do {
                let profile = try DroneProfile.loadBundled(id: id)
                XCTAssertEqual(profile.id, id, "id differs from the file name")
                XCTAssertNil(profile.basedOn, id)
                XCTAssertTrue(names.insert(profile.name).inserted, "duplicate name \(profile.name)")
            } catch {
                XCTFail("\(id): \(error)")
            }
        }
        XCTAssertEqual(Set(DroneProfile.builtInIDs).count, DroneProfile.builtInIDs.count, "duplicate id")
    }

    func testBundledFilesAndIDListAreTheSameSet() throws {
        let urls = try XCTUnwrap(Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil))
        XCTAssertEqual(Set(urls.map { $0.deletingPathExtension().lastPathComponent }),
                       Set(DroneProfile.builtInIDs))
    }

    func testBuiltInHoldsEveryProfileInListOrder() {
        XCTAssertEqual(DroneProfile.builtIn.map(\.id), table.map(\.id))
    }

    /// The About page says that every assumed value is marked "Not verified yet", but the
    /// settings have no such mark for the ND set. Give it one before an ND set may be assumed.
    func testNoNDSetIsAssumed() {
        for profile in DroneProfile.builtIn {
            XCTAssertTrue(profile.video.ndSetStops?.source.isVerified ?? true, profile.id)
        }
    }

    func testValuesMatchResearchTable() throws {
        XCTAssertEqual(DroneProfile.builtInIDs, table.map(\.id))
        for expected in table {
            let profile = try DroneProfile.loadBundled(id: expected.id)
            let video = profile.video
            let id = expected.id
            XCTAssertEqual(profile.name, expected.name, id)
            XCTAssertEqual(video.aperture.values, expected.apertures, id)
            XCTAssertEqual(video.colorProfiles.map {
                "\($0.id)|\($0.name)|\($0.kind.rawString)|\(Int($0.isoMin))-\(Int($0.isoMax))"
            }, expected.colors, id)
            XCTAssertEqual(video.frameRates.map(\.fps), expected.fps, id)
            let caps = video.frameRates.compactMap { rate in rate.isoMaxOverride.map { (rate.fps, $0) } }
            XCTAssertEqual(Dictionary(uniqueKeysWithValues: caps), expected.caps, id)
            XCTAssertEqual(video.ndSetStops?.values, expected.ndStops, id)
            XCTAssertEqual(otherSources(video), expected.otherSources, id)
            XCTAssertEqual(video.isoManualSteps.value, .full, id)
            XCTAssertEqual(video.shutters.values, [
                8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640,
                500, 400, 320, 240, 200, 160, 120, 100, 80, 60, 50, 40, 30, 25,
            ], id)
            if id != "dji-mini-5-pro" {
                XCTAssertTrue(video.frameRates.allSatisfy { $0.fastestShutter == nil && $0.shutters == nil }, id)
            }
        }
    }

    /// Every choice the pickers can offer gives a recommendation within the
    /// limits of the expected table (not of the loaded profile).
    func testRecommendationExistsWithinLimitsForEveryChoice() throws {
        for expected in table {
            let profile = try DroneProfile.loadBundled(id: expected.id)
            for rate in profile.video.frameRates {
                for (color, limits) in zip(profile.video.colorProfiles, expected.colors) {
                    let range = try XCTUnwrap(limits.split(separator: "|").last)
                        .split(separator: "-").compactMap { Double($0) }
                    let isoMax = min(range[1], expected.caps[rate.fps] ?? .infinity)
                    for aperture in profile.video.aperture.values {
                        for ev in [5.0, 12, 18] {
                            for third in [false, true] {
                                let context = "\(expected.id), \(rate.fps) fps, \(color.id), f/\(aperture), EV \(ev), third \(third)"
                                guard let result = Exposure.recommend(
                                    ev: ev, ownedStops: [3, 5], fps: rate.fps, profile: profile,
                                    colorProfileID: color.id, aperture: aperture, thirdStopISO: third
                                ), let owned = result.bestOwned else {
                                    XCTFail("no recommendation: \(context)")
                                    continue
                                }
                                for settings in [result.ideal, owned] {
                                    XCTAssertLessThanOrEqual(settings.shutter, 1 / rate.fps + 1e-9, context)
                                    XCTAssertGreaterThanOrEqual(settings.iso, range[0], context)
                                    XCTAssertLessThanOrEqual(settings.iso, isoMax, context)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// By hand: EV 15 behind ND64 is EV 9. At f/2 the exact shutter at ISO 100 is
    /// 4/512 = 1/128 s, nearest offered 1/120 s. At f/4 it is 16/512 = 1/32 s, slower
    /// than the 180° rule; ISO 200 with 1/60 s (exact 1/64 s) scores best.
    func testHandComputedMavic4Pro() throws {
        let profile = try DroneProfile.loadBundled(id: "dji-mavic-4-pro")
        func settings(aperture: Double) throws -> ExposureSettings {
            try XCTUnwrap(Exposure.settings(ev: 15, filterStops: 6, fps: 25, profile: profile,
                                            colorProfileID: "normal", aperture: aperture))
        }
        let open = try settings(aperture: 2)
        XCTAssertEqual(open.shutter, 1.0 / 120)
        XCTAssertEqual(open.iso, 100)
        let closed = try settings(aperture: 4)
        XCTAssertEqual(closed.shutter, 1.0 / 60)
        XCTAssertEqual(closed.iso, 200)
    }
}
