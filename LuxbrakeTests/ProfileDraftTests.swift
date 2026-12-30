import XCTest
@testable import Luxbrake

/// The editing rules for own profiles.
final class ProfileDraftTests: XCTestCase {
    private let mini5Pro = DroneProfile.miniFiveProFallback
    private let mavic4Pro = DroneProfile.selected(id: "dji-mavic-4-pro", own: [])

    private func rate(_ fps: Double, in profile: DroneProfile) -> FrameRateSpec? {
        profile.video.frameRates.first { $0.fps == fps }
    }

    // MARK: Sources

    func testUntouchedDraftIsTheOpenedProfile() {
        for profile in DroneProfile.builtIn { XCTAssertEqual(ProfileDraft(profile).profile, profile) }
    }

    func testOnlyChangedEntriesGetTheSourceUser() {
        var draft = ProfileDraft(mavic4Pro)
        draft.aperture = .fixed(2)
        draft.colorProfiles[1].isoMax = 3200
        draft.fastestShutter = 4000
        draft.removedISOCaps = [120]
        var expected = mavic4Pro
        expected.video.aperture = SourcedValues(values: [2], source: .user)
        expected.video.colorProfiles[1].isoMax = 3200
        expected.video.colorProfiles[1].source = .user
        expected.video.shutters = SourcedValues(values: mavic4Pro.video.shutters.values.filter { $0 <= 4000 },
                                                source: .user)
        expected.video.frameRates[6].isoMaxOverride = nil
        expected.video.frameRates[6].source = .user
        XCTAssertEqual(draft.profile, expected)
    }

    func testRevertedEntriesKeepTheirSource() {
        var draft = ProfileDraft(mavic4Pro)
        draft.aperture = .fixed(4)
        draft.colorProfiles[0].isoMin = 200
        draft.fastestShutter = 1000
        draft.frameRates.remove(24)
        XCTAssertNotEqual(draft.profile, mavic4Pro)
        draft.aperture = .range(2, 11)
        draft.colorProfiles[0].isoMin = 100
        draft.fastestShutter = 8000
        draft.frameRates.insert(24)
        XCTAssertEqual(draft.profile, mavic4Pro)
    }

    /// Also restores the 1/16000 at 60 and 120 fps and their sources.
    func testOpenedFastestShutterIsARevert() {
        var draft = ProfileDraft(mini5Pro)
        draft.fastestShutter = 4000
        XCTAssertNil(rate(60, in: draft.profile)?.fastestShutter)
        draft.fastestShutter = 8000
        XCTAssertEqual(draft.profile, mini5Pro)
    }

    func testRenamingChangesNoSource() {
        var draft = ProfileDraft(mini5Pro)
        draft.name = " My drone \n"
        draft.colorProfiles[0].name = " Standard "
        var expected = mini5Pro
        expected.name = "My drone"
        expected.video.colorProfiles[0].name = "Standard"
        XCTAssertEqual(draft.profile, expected)
    }

    // MARK: Frame rates

    func testFrameRateSwitchedOffAndOnGetsItsValuesBack() {
        var draft = ProfileDraft(mini5Pro)
        draft.frameRates.remove(120)
        XCTAssertNil(rate(120, in: draft.profile))
        draft.frameRates.insert(120)
        XCTAssertEqual(rate(120, in: draft.profile),
                       FrameRateSpec(fps: 120, fastestShutter: 16000, shutters: nil,
                                     isoMaxOverride: 6400, source: .assumed))
    }

    func testNewFrameRateHasNoSpecialValues() {
        var draft = ProfileDraft(mini5Pro)
        draft.frameRates.insert(100)
        XCTAssertEqual(draft.profile.video.frameRates.map(\.fps), [24, 25, 30, 48, 50, 60, 100, 120])
        XCTAssertEqual(rate(100, in: draft.profile), FrameRateSpec(fps: 100, source: .user))
        XCTAssertEqual(rate(120, in: draft.profile), mini5Pro.video.frameRates[6])
    }

    // MARK: Fastest shutter

    /// One field in the editor sets the limit for the whole drone, also where a frame rate had its own.
    func testFastestShutterAppliesToAllFrameRates() {
        var draft = ProfileDraft(mini5Pro)
        draft.fastestShutter = 16000
        let video = draft.profile.video
        XCTAssertEqual(video.shutters.values, [16000] + mini5Pro.video.shutters.values)
        for rate in video.frameRates {
            XCTAssertNil(rate.fastestShutter)
            XCTAssertEqual(video.shutterDenominators(for: rate).first, 16000)
        }
        draft.fastestShutter = 4000
        XCTAssertEqual(Array(draft.profile.video.shutters.values.prefix(2)), [4000, 3200])
        XCTAssertEqual(draft.profile.video.shutters.values.last, 25)
    }

    /// A list that starts at 1/1000 gets the known values up to the chosen one.
    func testFastestShutterExtendsWithKnownValues() {
        var short = mini5Pro
        short.video.shutters.values = [1000, 500, 30]
        var draft = ProfileDraft(short)
        draft.fastestShutter = 4000
        XCTAssertEqual(draft.profile.video.shutters.values, [4000, 3200, 2500, 2000, 1600, 1250, 1000, 500, 30])
    }

    /// Its 1/16000 must not come back in front of a list that starts there too.
    func testFastestShutterAlsoCoversAFrameRateThatWasOff() throws {
        var draft = ProfileDraft(mini5Pro)
        draft.frameRates.remove(60)
        draft.fastestShutter = 16000
        draft.frameRates.insert(60)
        XCTAssertEqual(rate(60, in: draft.profile), FrameRateSpec(fps: 60, source: .user))
        XCTAssertNoThrow(try draft.profile.validate())
    }

    // MARK: Aperture

    func testApertureRangeHoldsTheThirdStopsAndBothEnds() {
        var draft = ProfileDraft(mini5Pro)
        func values(_ aperture: ProfileDraft.Aperture) -> [Double] {
            draft.aperture = aperture
            return draft.profile.video.aperture.values
        }
        XCTAssertEqual(values(.range(2.8, 4)), [2.8, 3.2, 3.5, 4])
        XCTAssertEqual(values(.range(4, 2.8)), [2.8, 3.2, 3.5, 4])
        XCTAssertEqual(values(.range(1.7, 2.1)), [1.7, 1.8, 2, 2.1])
        XCTAssertEqual(values(.range(2.8, 2.8)), [2.8])
        XCTAssertEqual(values(.fixed(1.7)), [1.7])
    }

    func testApertureRangeWithoutANumberIsAnApertureError() {
        for range in [(4, Double.nan), (.nan, 4), (4, .infinity), (-.infinity, 4)] as [(Double, Double)] {
            var draft = ProfileDraft(mini5Pro)
            draft.aperture = .range(range.0, range.1)
            XCTAssertThrowsError(try draft.profile.validate(), "\(range)") {
                XCTAssertEqual($0 as? DroneProfileError, .nonPositiveNumber(field: "aperture"), "\(range)")
            }
        }
    }

    /// Going back to the opened ends keeps a list with other steps.
    func testOpenedApertureListSurvivesTheSameEnds() {
        var opened = mavic4Pro
        opened.video.aperture.values = [2.8, 4, 5.6]
        var draft = ProfileDraft(opened)
        draft.aperture = .range(2.8, 5.6)
        XCTAssertEqual(draft.profile, opened)
    }

    // MARK: Errors and fields

    /// Whatever the user picks: valid, or an error the editor can show at a field.
    /// It shows color profile errors only with an id, so none may lack one.
    func testEveryErrorHasAField() {
        let shutters = ProfileDraft.knownShutters.map(Optional.some) + [nil, .nan]
        let apertures: [ProfileDraft.Aperture?] = [nil, .fixed(0), .fixed(.nan), .fixed(100), .range(0, 4), .range(4, .nan), .range(2.8, 4)]
        let rates: [Set<Double>?] = [nil, [], [24, 240], [24, 60, 120]]
        let isos: [(Double, Double)?] = [nil, (6400, 100), (12800, 102_400), (125, 160)]
        var seen: [String] = []
        for profile in DroneProfile.builtIn {
            for shutter in shutters { for aperture in apertures { for fps in rates { for iso in isos {
                var draft = ProfileDraft(profile)
                draft.fastestShutter = shutter
                draft.aperture = aperture
                if let fps { draft.frameRates = fps }
                if let iso { (draft.colorProfiles[0].isoMin, draft.colorProfiles[0].isoMax) = iso }
                do {
                    try draft.profile.validate()
                } catch {
                    guard let error = error as? DroneProfileError, let field = ProfileDraft.field(for: error)
                    else { return XCTFail("\(profile.id): no field for \(error)") }
                    let name = "\(field)"
                    if !seen.contains(name) { seen.append(name) }
                }
            } } } }
        }
        XCTAssertEqual(seen.sorted(), ["aperture", "colorProfile(id: Optional(\"normal\"))",
                                       "fastestShutter", "frameRates", "isoCap(fps: 120.0)"])
    }

    func testNameErrorsPointAtTheirField() {
        func field(_ change: (inout ProfileDraft) -> Void) -> ProfileDraft.Field? {
            var draft = ProfileDraft(mini5Pro)
            change(&draft)
            return draft.problem?.field
        }
        XCTAssertEqual(field { $0.name = " " }, .name)
        XCTAssertEqual(field { $0.colorProfiles[1].name = "" }, .colorProfile(id: "hlg"))
        XCTAssertNil(field { $0.name = "Mine" })
    }

    /// Every problem the pickers can cause has its own sentence, not the general one.
    func testReachableProblemsHaveTheirOwnMessage() {
        func message(_ profile: DroneProfile, _ change: (inout ProfileDraft) -> Void) -> String? {
            var draft = ProfileDraft(profile)
            change(&draft)
            return draft.problem?.error.editorMessage
        }
        let messages = [
            message(mini5Pro) { $0.name = "" },
            message(mini5Pro) { $0.setFixedAperture(text: "") },
            message(mini5Pro) { $0.colorProfiles[0].isoMin = 25_600 },
            message(mini5Pro) { $0.frameRates = [] },
            message(mavic4Pro) { $0.colorProfiles[0].isoMin = 6400 },
            message(mini5Pro) { $0.fastestShutter = 25 },
        ]
        let general = DroneProfileError.malformed("").editorMessage
        XCTAssertFalse(messages.contains(nil))
        XCTAssertFalse(messages.contains(general))
        XCTAssertEqual(Set(messages).count, messages.count)
        XCTAssertNil(message(mini5Pro) { _ in })
        for text in ["65", "0.4"] {
            XCTAssertEqual(message(mini5Pro) { $0.setFixedAperture(text: text) }, messages[1], "out of range: \(text)")
        }
    }

    // MARK: Choices the editor offers

    func testChoicesIncludeTheOpenedValues() {
        var opened = mini5Pro
        opened.video.colorProfiles[0].isoMin = 125
        opened.video.colorProfiles[0].isoMax = 5000
        opened.video.frameRates[0].fps = 15
        opened.video.shutters.values[0] = 12000
        opened.video.aperture.values = [1.7, 12]
        let draft = ProfileDraft(opened)
        XCTAssertEqual(draft.isoChoices(colorProfileID: "normal"),
                       [100, 125, 200, 400, 800, 1600, 3200, 5000, 6400, 12800, 25600, 51200, 102_400])
        XCTAssertEqual(draft.isoChoices(colorProfileID: "hlg"),
                       [100, 200, 400, 800, 1600, 3200, 6400, 12800, 25600, 51200, 102_400])
        XCTAssertEqual(draft.frameRateChoices, [15, 24, 25, 30, 48, 50, 60, 100, 120, 200, 240])
        XCTAssertEqual(Array(draft.fastestShutterChoices.prefix(3)), [16000, 12000, 8000])
        XCTAssertEqual(draft.shownFastestShutter, 12000)
        XCTAssertEqual(Array(draft.apertureChoices.prefix(4)), [1.4, 1.6, 1.7, 1.8])
        XCTAssertEqual(Array(draft.apertureChoices.suffix(5)), [11, 12, 13, 14, 16])
    }

    /// "1/8000", but 1/16000 at 60 and 120 fps; a new value ends that, the opened one restores it.
    func testShutterExceptionsAreShownWithTheOpenedValue() {
        var draft = ProfileDraft(mini5Pro)
        XCTAssertEqual(draft.shutterExceptions, [.init(frameRates: [60, 120], fastest: 16000)])
        draft.frameRates.remove(60)
        XCTAssertEqual(draft.shutterExceptions, [.init(frameRates: [120], fastest: 16000)])
        draft.fastestShutter = 4000
        XCTAssertEqual(draft.shutterExceptions, [])
        draft.fastestShutter = 8000
        XCTAssertEqual(draft.shutterExceptions, [.init(frameRates: [120], fastest: 16000)])
    }

    func testISOCapsAreListedUntilRemoved() {
        var draft = ProfileDraft(mavic4Pro)
        XCTAssertEqual(draft.isoCaps, [.init(fps: 120, iso: 3200)])
        draft.frameRates.remove(120)
        XCTAssertEqual(draft.isoCaps, [])
        draft.frameRates.insert(120)
        draft.removedISOCaps.insert(120)
        XCTAssertEqual(draft.isoCaps, [])
        XCTAssertEqual(ProfileDraft(DroneProfile.selected(id: "dji-air-3", own: [])).isoCaps, [])
    }

    // MARK: Aperture input

    func testSwitchingTheApertureKindAndBack() {
        var fixed = ProfileDraft(mini5Pro)
        XCTAssertFalse(fixed.isApertureAdjustable)
        fixed.isApertureAdjustable = true
        XCTAssertEqual(fixed.apertureEnds, .init(from: 1.8, to: 11))
        fixed.apertureEnds.to = 2.2
        XCTAssertEqual(fixed.profile.video.aperture.values, [1.8, 2, 2.2])
        fixed.isApertureAdjustable = false
        XCTAssertEqual(fixed.profile, mini5Pro)

        var adjustable = ProfileDraft(mavic4Pro)
        XCTAssertEqual(adjustable.apertureEnds, .init(from: 2, to: 11))
        adjustable.isApertureAdjustable = false
        XCTAssertEqual(adjustable.profile.video.aperture.values, [2])
        adjustable.isApertureAdjustable = true
        XCTAssertEqual(adjustable.profile, mavic4Pro)
    }

    func testApertureTextTakesCommaAndPoint() {
        for text in ["2.8", "2,8", " 2,80 "] {
            var draft = ProfileDraft(mini5Pro)
            draft.setFixedAperture(text: text)
            XCTAssertEqual(draft.profile.video.aperture.values, [2.8], text)
        }
        for text in ["", "abc", "1.8.2", "1,8.2", "-2", "nan", "0x2", "1e1", "0", "65"] {
            var draft = ProfileDraft(mini5Pro)
            draft.setFixedAperture(text: text)
            XCTAssertEqual(draft.problem?.field, .aperture, text)
        }
    }

    func testChangesAreNoticedAndForgottenWhenReverted() {
        var draft = ProfileDraft(mini5Pro)
        XCTAssertFalse(draft.hasChanges)
        draft.setFixedAperture(text: "")
        XCTAssertTrue(draft.hasChanges)
        draft.setFixedAperture(text: "1,8")
        XCTAssertFalse(draft.hasChanges)
        draft.name = "Mine"
        XCTAssertTrue(draft.hasChanges)
    }
}
