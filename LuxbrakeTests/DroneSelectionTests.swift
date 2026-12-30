import XCTest
@testable import Luxbrake

/// The stored drone id and the stored inputs, resolved on read, and
/// the groups of unverified values the settings hint names.
final class DroneSelectionTests: XCTestCase {
    private let mini5Pro = DroneProfile.selected(id: "dji-mini-5-pro", own: []).video

    private func video(_ id: String) -> DroneProfile.Video {
        let profile = DroneProfile.selected(id: id, own: [])
        XCTAssertEqual(profile.id, id)
        return profile.video
    }

    // MARK: Selected drone

    func testStoredIDSelectsThatDrone() {
        for id in DroneProfile.builtInIDs {
            XCTAssertEqual(DroneProfile.selected(id: id, own: []).id, id)
        }
    }

    func testUnknownStoredIDGivesMini5Pro() {
        XCTAssertEqual(DroneProfile.defaultID, "dji-mini-5-pro")
        for id in ["", "dji-mini-99", "DJI-MINI-3", "../dji-mini-3"] {
            XCTAssertEqual(DroneProfile.selected(id: id, own: []), DroneProfile.miniFiveProFallback, id)
        }
    }

    func testShortNameDropsTheMaker() {
        XCTAssertEqual(DroneProfile.selected(id: "dji-mavic-3-classic", own: []).shortName, "Mavic 3 Classic")
        var other = DroneProfile.miniFiveProFallback
        other.name = "My DJI Mini"
        XCTAssertEqual(other.shortName, "My DJI Mini")
    }

    // MARK: Stored inputs across a drone change and back

    func testFPSAcrossDroneChange() {
        XCTAssertEqual(mini5Pro.resolvedFPS(120), 120)
        XCTAssertEqual(video("dji-mini-4-pro").resolvedFPS(120), 100)
        XCTAssertEqual(video("dji-mini-3").resolvedFPS(120), 60)
    }

    func testColorProfileAcrossDroneChange() {
        XCTAssertEqual(video("dji-mavic-4-pro").resolvedColorProfile(id: "dlog")?.id, "dlog")
        XCTAssertEqual(mini5Pro.resolvedColorProfile(id: "dlog")?.id, "normal")
        XCTAssertEqual(video("dji-flip").resolvedColorProfile(id: "dlogm")?.id, "dlogm")
    }

    func testApertureAcrossDroneChange() {
        XCTAssertEqual(video("dji-mavic-4-pro").resolvedAperture(2.2), 2.2)
        XCTAssertEqual(video("dji-mavic-3-pro").resolvedAperture(2.2), 2.8)
        XCTAssertEqual(mini5Pro.resolvedAperture(2.2), 1.8)
    }

    func testDroneShutterAcrossDroneChange() {
        XCTAssertEqual(mini5Pro.resolvedShutter(16000, fps: 60), 16000)
        XCTAssertEqual(video("dji-mini-4-pro").resolvedShutter(16000, fps: 60), 8000)
        XCTAssertEqual(mini5Pro.resolvedShutter(30, fps: 25), 30)
        XCTAssertEqual(mini5Pro.resolvedShutter(30, fps: 120), 120, "never slower than one frame")
    }

    func testDroneISOAcrossDroneChange() {
        XCTAssertEqual(mini5Pro.resolvedAutoISO(12800), 12800)
        XCTAssertEqual(video("dji-mini-3").resolvedAutoISO(12800), 3200)
        XCTAssertEqual(video("dji-mini-3").resolvedAutoISO(125), 125, "Auto shows third stops")
    }

    // MARK: Nearest value in stops

    /// Exactly one stop to both sides: the faster shutter and the lower ISO.
    func testTiesGiveFasterShutterAndLowerISO() {
        var v = mini5Pro
        v.shutters.values = [200, 50]
        XCTAssertEqual(v.resolvedShutter(100, fps: 25), 200)
        // Third stops between 100 and 125 only: 111.8 is halfway in stops.
        v.colorProfiles = [v.colorProfiles[0]]
        v.colorProfiles[0].isoMax = 125
        XCTAssertEqual(Exposure.autoISOSteps(v), [100, 125])
        XCTAssertEqual(v.resolvedAutoISO((100.0 * 125).squareRoot()), 100)
    }

    /// 1/400 is nearer to 1/250 by difference, but nearer to 1/600 in stops.
    func testNearestIsMeasuredInStops() {
        XCTAssertEqual(DroneProfile.Video.nearestInStops(to: 400, in: [600, 250]), 600)
    }

    func testUnusableStoredValuesNeverTrap() {
        for stored in [0, -5, Double.nan, .infinity] {
            XCTAssertEqual(mini5Pro.resolvedShutter(stored, fps: 25), 8000)
            XCTAssertEqual(mini5Pro.resolvedAutoISO(stored), 100)
        }
        XCTAssertEqual(DroneProfile.Video.nearestInStops(to: 100, in: []), 100)
    }

    // MARK: ISO rows in Settings

    func testISOLabelNamesTheFrameRateWhereItsCapBinds() {
        func label(_ drone: String, _ color: String, _ fps: Double) -> String? {
            let video = video(drone)
            return video.colorProfiles.first { $0.id == color }.map { video.isoLabel(for: $0, fps: fps) }
        }
        XCTAssertEqual(label("dji-mavic-4-pro", "normal", 120), "ISO 100–3200 (120 fps)")
        XCTAssertEqual(label("dji-mavic-4-pro", "dlog", 120), "ISO 400–3200 (120 fps)")
        XCTAssertEqual(label("dji-mavic-4-pro", "normal", 25), "ISO 100–12800")
        XCTAssertEqual(label("dji-mavic-4-pro", "dlog", 25), "ISO 400–6400")
        XCTAssertEqual(label("dji-mini-5-pro", "normal", 120), "ISO 100–6400 (120 fps)")
        XCTAssertEqual(label("dji-mini-5-pro", "hlg", 120), "ISO 100–3200", "the cap does not bind")
    }

    // MARK: Unverified values

    func testUnverifiedGroupsPerDrone() {
        XCTAssertEqual(mini5Pro.unverifiedGroups, [.frameRates])
        XCTAssertEqual(video("dji-mini-4-pro").unverifiedGroups, [.isoSteps, .shutters])
        XCTAssertEqual(video("dji-mavic-4-pro").unverifiedGroups, [.aperture, .isoSteps, .shutters])
        XCTAssertEqual(video("dji-mini-3-pro").unverifiedGroups, [.isoRange, .isoSteps, .shutters])
    }

    func testOnlyFieldAndOfficialCountAsVerified() {
        for source in [ProfileSource.field, .official] { XCTAssertTrue(source.isVerified) }
        for source in [ProfileSource.secondary, .assumed, .user, .unknown("community")] {
            XCTAssertFalse(source.isVerified, source.rawString)
        }
        var all = mini5Pro
        for i in all.frameRates.indices { all.frameRates[i].source = .official }
        XCTAssertEqual(all.unverifiedGroups, [], "no hint when everything is verified")
    }
}
