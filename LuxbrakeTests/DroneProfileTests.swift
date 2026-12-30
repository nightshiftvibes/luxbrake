import XCTest
@testable import Luxbrake

/// Pins the drone profile format v1: bundled file, golden fixture,
/// compatibility rules and one rejection per validator rule.
final class DroneProfileTests: XCTestCase {
    private var testBundle: Bundle { Bundle(for: Self.self) }

    private func fixtureData() throws -> Data {
        let url = try XCTUnwrap(testBundle.url(forResource: "profile-v1", withExtension: "json"),
                                "fixture missing from the test bundle")
        return try Data(contentsOf: url)
    }

    private func bundledProfile() throws -> DroneProfile {
        try DroneProfile.loadBundled(id: "dji-mini-5-pro")
    }

    /// Asserts that `profile` fails validation with exactly `expected`.
    private func assertRejects(_ profile: DroneProfile, _ expected: DroneProfileError,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try profile.validate(), file: file, line: line) { error in
            XCTAssertEqual(error as? DroneProfileError, expected, file: file, line: line)
        }
    }

    /// Valid base for the rejection tests: each test changes one thing.
    private var valid: DroneProfile { DroneProfile.miniFiveProFallback }

    /// Parses JSON, applies `change` to the object and serialises it again.
    private func modifiedJSON(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        change(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    // MARK: Bundled profile

    func testBundledProfileLoadsAndValidates() throws {
        let profile = try bundledProfile()
        XCTAssertNoThrow(try profile.validate())
        XCTAssertEqual(profile.schemaVersion, 1)
        XCTAssertEqual(profile.id, "dji-mini-5-pro")
        XCTAssertNil(profile.basedOn)
        XCTAssertEqual(profile.video.aperture.values, [1.8])
        XCTAssertEqual(profile.video.colorProfiles.map(\.id), ["normal", "hlg", "dlogm"])
        XCTAssertEqual(profile.video.frameRates.map(\.fps), [24, 25, 30, 48, 50, 60, 120],
                       "no 100 fps: the maker's data sheet does not list it")
    }

    func testCompiledFallbackEqualsBundledFile() throws {
        XCTAssertEqual(try bundledProfile(), DroneProfile.miniFiveProFallback)
        XCTAssertEqual(DroneProfile.miniFivePro, DroneProfile.miniFiveProFallback)
    }

    func testColorProfileIDsMatchStoredPreferenceValues() throws {
        XCTAssertEqual(try bundledProfile().video.colorProfiles.map(\.id),
                       ["normal", "hlg", "dlogm"])
    }

    func testDerivedShuttersEqualTodaysList() throws {
        let video = try bundledProfile().video
        for rate in video.frameRates {
            XCTAssertEqual(video.shutterDenominators(fps: rate.fps),
                           ReferenceBeforeProfiles.Exposure.shutterDenominators(fps: rate.fps),
                           "at \(rate.fps) fps")
        }
    }

    func testMissingBundledFileThrows() {
        XCTAssertThrowsError(try DroneProfile.loadBundled(id: "no-such-drone")) { error in
            XCTAssertEqual(error as? DroneProfileError, .fileNotFound(id: "no-such-drone"))
        }
    }

    // MARK: Round trip and golden fixture

    func testRoundTripKeepsProfile() throws {
        for profile in [try bundledProfile(), try DroneProfile.decode(from: fixtureData())] {
            XCTAssertEqual(try DroneProfile.decode(from: profile.encoded()), profile)
        }
    }

    /// Frozen v1 file: every future app version must still read it.
    func testGoldenFixtureV1() throws {
        let p = try DroneProfile.decode(from: fixtureData())
        XCTAssertEqual(p.schemaVersion, 1)
        XCTAssertEqual(p.id, "3F2504E0-4F89-41D3-9A0C-0305E82C3301")
        XCTAssertEqual(p.name, "Fixture variable-aperture camera")
        XCTAssertEqual(p.basedOn, "fixture-builtin")

        let v = p.video
        XCTAssertEqual(v.aperture, SourcedValues(values: [2.8, 3.5, 4, 5.6, 8, 11], source: .user))
        XCTAssertEqual(v.isoManualSteps, SourcedValue(value: .third, source: .secondary))
        XCTAssertEqual(v.colorProfiles, [
            ColorProfileSpec(id: "normal", name: "Normal", kind: .standard,
                             isoMin: 100, isoMax: 6400, source: .official),
            ColorProfileSpec(id: "dlog", name: "D-Log", kind: .log,
                             isoMin: 400, isoMax: 1600, source: .assumed),
        ])
        XCTAssertEqual(v.shutters, SourcedValues(values: [8000, 4000, 2000, 1000, 500, 250, 125, 60, 30],
                                                 source: .official))
        XCTAssertEqual(v.frameRates, [
            FrameRateSpec(fps: 30, fastestShutter: nil, shutters: nil, isoMaxOverride: nil,
                          source: .official),
            FrameRateSpec(fps: 60, fastestShutter: 16000, shutters: nil, isoMaxOverride: 3200,
                          source: .field),
            FrameRateSpec(fps: 120, fastestShutter: nil,
                          shutters: SourcedValues(values: [10000, 5000, 1000, 240, 120], source: .user),
                          isoMaxOverride: nil, source: .user),
        ])
        XCTAssertEqual(v.ndSetStops, SourcedValues(values: [], source: .official))

        XCTAssertEqual(v.shutterDenominators(fps: 30), [8000, 4000, 2000, 1000, 500, 250, 125, 60, 30])
        XCTAssertEqual(v.shutterDenominators(fps: 60), [16000, 8000, 4000, 2000, 1000, 500, 250, 125, 60])
        XCTAssertEqual(v.shutterDenominators(fps: 120), [10000, 5000, 1000, 240, 120])
    }

    // MARK: Names

    func testNamesHaveOneToFortyCharactersInOneLine() {
        let forty = String(repeating: "ä", count: 40)
        for name in ["A", "Air 3", forty] {
            var profile = valid
            profile.name = name
            profile.video.colorProfiles[1].name = name
            XCTAssertNoThrow(try profile.validate(), name)
        }
        for name in ["", " ", forty + "a", " Air 3", "Air 3\n", "Air\n3", "Air\r\n3", "Air\u{2028}3"] {
            var profile = valid
            profile.name = name
            assertRejects(profile, .invalidName(colorProfileID: nil))
            profile = valid
            profile.video.colorProfiles[1].name = name
            assertRejects(profile, .invalidName(colorProfileID: "hlg"))
        }
    }

    func testOptionalBlocksMayBeMissing() throws {
        let data = try modifiedJSON(try fixtureData()) { root in
            root.removeValue(forKey: "basedOn")
            var video = root["video"] as! [String: Any]
            video.removeValue(forKey: "ndSetStops")
            root["video"] = video
        }
        let p = try DroneProfile.decode(from: data)
        XCTAssertNil(p.basedOn)
        XCTAssertNil(p.video.ndSetStops)
    }

    // MARK: Compatibility

    /// Unknown kind, source and isoManualSteps decode to `.unknown` and re-encode
    /// unchanged; an extra key is ignored (and not written back).
    func testUnknownValuesAreKeptAndExtraKeysIgnored() throws {
        let data = try modifiedJSON(try fixtureData()) { root in
            root["futureTopLevelKey"] = ["anything": 1]
            var video = root["video"] as! [String: Any]
            var profiles = video["colorProfiles"] as! [[String: Any]]
            profiles[0]["kind"] = "cinelike"
            profiles[0]["source"] = "community"
            profiles[0]["futureKey"] = true
            video["colorProfiles"] = profiles
            video["isoManualSteps"] = ["value": "half", "source": "field"]
            root["video"] = video
        }
        let p = try DroneProfile.decode(from: data)
        XCTAssertEqual(p.video.colorProfiles[0].kind, .unknown("cinelike"))
        XCTAssertEqual(p.video.colorProfiles[0].source, .unknown("community"))
        XCTAssertEqual(p.video.isoManualSteps.value, .unknown("half"))
        XCTAssertEqual(p.video.isoManualSteps.value.stepsPerStop, 1, "unknown steps count as full")

        let reencoded = try p.encoded()
        XCTAssertEqual(try DroneProfile.decode(from: reencoded), p)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])
        let video = try XCTUnwrap(object["video"] as? [String: Any])
        let first = try XCTUnwrap((video["colorProfiles"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["kind"] as? String, "cinelike")
        XCTAssertEqual(first["source"] as? String, "community")
        XCTAssertEqual((video["isoManualSteps"] as? [String: Any])?["value"] as? String, "half")
        XCTAssertNil(object["futureTopLevelKey"])
        XCTAssertNil(first["futureKey"])
    }

    func testNewerSchemaVersionIsTypedError() throws {
        // A newer file may not even have the v1 shape.
        let data = Data(#"{"schemaVersion": 2, "cameras": []}"#.utf8)
        XCTAssertThrowsError(try DroneProfile.decode(from: data)) { error in
            XCTAssertEqual(error as? DroneProfileError, .newerSchemaVersion(2))
        }
    }

    func testSchemaVersionBelowOneIsRejected() throws {
        let data = try modifiedJSON(try fixtureData()) { $0["schemaVersion"] = 0 }
        XCTAssertThrowsError(try DroneProfile.decode(from: data)) { error in
            XCTAssertEqual(error as? DroneProfileError, .unsupportedSchemaVersion(0))
        }
    }

    func testMalformedFileIsTypedError() {
        for text in ["not json", #"{"schemaVersion": 1}"#] {
            XCTAssertThrowsError(try DroneProfile.decode(from: Data(text.utf8))) { error in
                guard case .malformed = error as? DroneProfileError else {
                    return XCTFail("expected .malformed, got \(error)")
                }
            }
        }
    }

    /// Decoding runs the validator: an invalid file never comes back as a profile.
    func testDecodeValidates() throws {
        let data = try modifiedJSON(try fixtureData()) { root in
            var video = root["video"] as! [String: Any]
            video["frameRates"] = []
            root["video"] = video
        }
        XCTAssertThrowsError(try DroneProfile.decode(from: data)) { error in
            XCTAssertEqual(error as? DroneProfileError, .emptyFrameRates)
        }
    }

    // MARK: Validator rules (one rejection each)

    func testRejectsEmptyColorProfiles() {
        var p = valid; p.video.colorProfiles = []
        assertRejects(p, .emptyColorProfiles)
    }

    func testRejectsEmptyFrameRates() {
        var p = valid; p.video.frameRates = []
        assertRejects(p, .emptyFrameRates)
    }

    func testRejectsEmptyShutters() {
        var p = valid; p.video.shutters.values = []
        assertRejects(p, .emptyShutters)
    }

    func testRejectsEmptyApertures() {
        var p = valid; p.video.aperture.values = []
        assertRejects(p, .emptyApertures)
    }

    func testRejectsNonFiniteOrNonPositiveNumbers() {
        var p = valid; p.video.aperture.values = [.nan]
        assertRejects(p, .nonPositiveNumber(field: "aperture"))
        p = valid; p.video.aperture.values = [0]
        assertRejects(p, .nonPositiveNumber(field: "aperture"))
        p = valid; p.video.colorProfiles[0].isoMin = -100
        assertRejects(p, .nonPositiveNumber(field: "isoMin"))
        p = valid; p.video.colorProfiles[0].isoMax = .infinity
        assertRejects(p, .nonPositiveNumber(field: "isoMax"))
        p = valid; p.video.frameRates[0].fps = 0
        assertRejects(p, .nonPositiveNumber(field: "fps"))
        p = valid; p.video.shutters.values[25] = -25
        assertRejects(p, .nonPositiveNumber(field: "shutters"))
        p = valid; p.video.frameRates[5].fastestShutter = .infinity
        assertRejects(p, .nonPositiveNumber(field: "fastestShutter"))
        p = valid; p.video.frameRates[0].isoMaxOverride = 0
        assertRejects(p, .nonPositiveNumber(field: "isoMaxOverride"))
        p = valid; p.video.ndSetStops?.values = [3, 0]
        assertRejects(p, .nonPositiveNumber(field: "ndSetStops"))
    }

    func testRejectsDuplicateFrameRate() {
        var p = valid; p.video.frameRates.append(FrameRateSpec(fps: 25, source: .user))
        assertRejects(p, .duplicateFrameRate(25))
    }

    func testRejectsDuplicateColorProfileID() {
        var p = valid; p.video.colorProfiles[2].id = "hlg"
        assertRejects(p, .duplicateColorProfileID("hlg"))
    }

    func testRejectsShuttersNotStrictlyDescending() {
        var p = valid; p.video.shutters.values.swapAt(0, 1)
        assertRejects(p, .shuttersNotDescending(fps: nil))
        p = valid; p.video.shutters.values.insert(8000, at: 0)
        assertRejects(p, .shuttersNotDescending(fps: nil))
        // fastestShutter not faster than the list head breaks the derived list.
        p = valid; p.video.frameRates[5].fastestShutter = 4000
        assertRejects(p, .shuttersNotDescending(fps: 60))
        p = valid; p.video.frameRates[5].fastestShutter = 8000
        assertRejects(p, .shuttersNotDescending(fps: 60))
        p = valid; p.video.frameRates[1].shutters = SourcedValues(values: [100, 200], source: .user)
        assertRejects(p, .shuttersNotDescending(fps: 25))
        // Checked as written, before the fps cut: at 50 fps only 1000 would remain.
        p = valid; p.video.shutters.values = [1000, 30, 40]
        assertRejects(p, .shuttersNotDescending(fps: nil))
        p = valid; p.video.frameRates[4].shutters = SourcedValues(values: [1000, 30, 40], source: .user)
        assertRejects(p, .shuttersNotDescending(fps: 50))
        // fastestShutter must beat the head of the override it prepends to.
        p = valid
        p.video.frameRates[5].shutters = SourcedValues(values: [20000, 1000], source: .user)
        assertRejects(p, .shuttersNotDescending(fps: 60))
    }

    func testRejectsISOMinAboveMax() {
        var p = valid; p.video.colorProfiles[1].isoMin = 6400
        assertRejects(p, .isoMinAboveMax(colorProfileID: "hlg"))
    }

    /// Sets the first color profile's ISO range and the profile's step size.
    private func profile(isoMin: Double, isoMax: Double, steps: ISOStepSize) -> DroneProfile {
        var p = valid
        p.video.isoManualSteps.value = steps
        p.video.frameRates[6].isoMaxOverride = nil  // only the range is under test
        p.video.colorProfiles[0].isoMin = isoMin
        p.video.colorProfiles[0].isoMax = isoMax
        return p
    }

    /// Every range must hold a full-stop ISO (100·2ⁿ), whatever `isoManualSteps`
    /// says, because the user's third-stop toggle may be off.
    func testRejectsColorProfileWithoutFullStopISO() {
        let cases: [(Double, Double, ISOStepSize)] = [
            (150, 199, .full), (3201, 6399, .full), (100.5, 100.6, .full),
            (130, 157, .third), (126, 127, .third),
            (150, 180, .third),  // holds the third stop 160, but no full stop
            (150, 180, .full),
        ]
        for (lo, hi, steps) in cases {
            assertRejects(profile(isoMin: lo, isoMax: hi, steps: steps),
                          .noISOStepInRange(colorProfileID: "normal"))
        }
    }

    func testAcceptsRangesHoldingAFullStop() {
        for (lo, hi, steps) in [(200.0, 200.0, ISOStepSize.full), (200, 200, .third),
                                (150, 200, .full), (3200, 3200, .third), (25, 25, .full),
                                (409_600, 409_600, .full)] {
            XCTAssertNoThrow(try profile(isoMin: lo, isoMax: hi, steps: steps).validate(),
                             "\(lo)–\(hi) \(steps)")
        }
    }

    /// Third stop 160 alone is not enough: the user may have the toggle off.
    func testThirdStopOnlyRangeIsRejected() {
        assertRejects(profile(isoMin: 160, isoMax: 160, steps: .third),
                      .noISOStepInRange(colorProfileID: "normal"))
    }

    func testRejectsISOCapLeavingNoStep() {
        let cases: [(isoMin: Double, cap: Double, ISOStepSize)] = [
            (100, 99.5, .full), (400, 399, .full), (100, 98, .third), (100, 50, .full),
        ]
        for (isoMin, cap, steps) in cases {
            var p = profile(isoMin: isoMin, isoMax: 12800, steps: steps)
            p.video.frameRates[6].isoMaxOverride = cap
            assertRejects(p, .noISOStepAtFrameRate(fps: 120, colorProfileID: "normal"))
        }
        var p = valid; p.video.frameRates[6].isoMaxOverride = 100
        XCTAssertNoThrow(try p.validate())
    }

    // MARK: Plausibility bounds and counts

    func testRejectsApertureOutOfRange() {
        for x in [0.4, 65] {
            var p = valid; p.video.aperture.values = [x]
            assertRejects(p, .outOfRange(field: "aperture"))
        }
        var p = valid; p.video.aperture.values = [64, 0.5]
        XCTAssertNoThrow(try p.validate())
    }

    func testRejectsISOOutOfRange() {
        var p = valid; p.video.colorProfiles[0].isoMin = 20
        assertRejects(p, .outOfRange(field: "isoMin"))
        p = valid; p.video.colorProfiles[0].isoMax = 819_200
        assertRejects(p, .outOfRange(field: "isoMax"))
        p = valid; p.video.frameRates[0].isoMaxOverride = 500_000
        assertRejects(p, .outOfRange(field: "isoMaxOverride"))
    }

    func testRejectsFPSOutOfRange() {
        var p = valid; p.video.frameRates[0].fps = 0.5
        assertRejects(p, .outOfRange(field: "fps"))
        p = valid; p.video.frameRates[0].fps = 1001
        assertRejects(p, .outOfRange(field: "fps"))
    }

    func testRejectsShutterOutOfRange() {
        var p = valid; p.video.shutters.values.append(0.5)
        assertRejects(p, .outOfRange(field: "shutters"))
        p = valid; p.video.shutters.values.insert(200_000, at: 0)
        assertRejects(p, .outOfRange(field: "shutters"))
        p = valid; p.video.frameRates[5].fastestShutter = 200_000
        assertRejects(p, .outOfRange(field: "fastestShutter"))
        p = valid; p.video.frameRates[0].shutters = SourcedValues(values: [200_000, 100], source: .user)
        assertRejects(p, .outOfRange(field: "shutters"))
    }

    func testRejectsNDStopsOutOfRange() {
        var p = valid; p.video.ndSetStops?.values = [3, 21]
        assertRejects(p, .outOfRange(field: "ndSetStops"))
    }

    func testAcceptsTheExactUpperEdges() {
        var p = valid
        p.name = String(repeating: "a", count: 40)
        p.video.aperture.values = [64]
        p.video.ndSetStops?.values = [20]
        p.video.shutters.values.insert(100_000, at: 0)
        p.video.colorProfiles[0].isoMax = 409_600
        p.video.frameRates = [FrameRateSpec(fps: 1000, isoMaxOverride: 409_600, source: .user)]
        XCTAssertNoThrow(try p.validate())

        p = valid
        p.video.frameRates[0].fastestShutter = 100_000
        p.video.frameRates[1].shutters = SourcedValues(values: [100_000, 100], source: .user)
        XCTAssertNoThrow(try p.validate())

        p = valid
        p.video.frameRates = (1...32).map { FrameRateSpec(fps: Double($0), source: .user) }
        p.video.colorProfiles = (1...32).map {
            ColorProfileSpec(id: "cp\($0)", name: "CP", kind: .standard, isoMin: 100, isoMax: 100, source: .user)
        }
        p.video.aperture.values = Array(repeating: 2.8, count: 64)
        p.video.ndSetStops?.values = Array(repeating: 3, count: 64)
        XCTAssertNoThrow(try p.validate())
    }

    func testRejectsTooManyListEntries() {
        let many = (1...65).map { Double(66 - $0) * 100 }  // 6500 … 100, descending
        var p = valid; p.video.shutters.values = many
        assertRejects(p, .tooManyEntries(field: "shutters"))
        p = valid; p.video.aperture.values = Array(repeating: 2.8, count: 65)
        assertRejects(p, .tooManyEntries(field: "aperture"))
        p = valid; p.video.ndSetStops?.values = Array(repeating: 3, count: 65)
        assertRejects(p, .tooManyEntries(field: "ndSetStops"))
        p = valid; p.video.frameRates[0].shutters = SourcedValues(values: many, source: .user)
        assertRejects(p, .tooManyEntries(field: "shutters"))
        p = valid; p.video.shutters.values = Array(many.prefix(64))
        XCTAssertNoThrow(try p.validate(), "64 entries are allowed")
    }

    func testRejectsTooManyFrameRatesOrColorProfiles() {
        var p = valid
        p.video.frameRates = (1...33).map { FrameRateSpec(fps: Double($0), source: .user) }
        assertRejects(p, .tooManyEntries(field: "frameRates"))
        p = valid
        p.video.colorProfiles = (1...33).map {
            ColorProfileSpec(id: "cp\($0)", name: "CP", kind: .standard,
                             isoMin: 100, isoMax: 100, source: .user)
        }
        assertRejects(p, .tooManyEntries(field: "colorProfiles"))
    }

    func testRejectsFrameRateWithoutShutter() {
        // Every override value is slower than one frame at 24 fps.
        var p = valid; p.video.frameRates[0].shutters = SourcedValues(values: [20, 10], source: .user)
        assertRejects(p, .noShutterAtFrameRate(24))
        p = valid; p.video.frameRates[0].shutters = SourcedValues(values: [], source: .user)
        assertRejects(p, .emptyShutters)
    }
}
