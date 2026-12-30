import Observation
import XCTest
@testable import Luxbrake

/// Own profiles on disk. Every test has its own temporary folder and
/// its own defaults; the app's real folder is never touched.
@MainActor
final class ProfileStoreTests: XCTestCase {
    private var folder: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private let air3 = DroneProfile.selected(id: "dji-air-3", own: [])

    override func setUp() async throws {
        suite = "ProfileStoreTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        folder = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        if FileManager.default.fileExists(atPath: folder.path) {
            try setFolderPermissions(0o700)
            try FileManager.default.removeItem(at: folder)
        }
    }

    private func makeStore() -> ProfileStore { ProfileStore(directory: folder, defaults: defaults) }

    private func setFolderPermissions(_ mode: Int) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: folder.path)
    }

    private func write(_ data: Data, as name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: name))
    }

    /// Every file in the folder with its bytes.
    private func files() throws -> [String: Data] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [:] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .reduce(into: [:]) { $0[$1.lastPathComponent] = try Data(contentsOf: $1) }
    }

    // MARK: Saving, loading, copying

    func testSavedProfilesAreReadBackSortedByName() throws {
        let store = makeStore()
        XCTAssertEqual(store.own, [])
        let profiles = ["b", "A 10", "A 2"].map { store.copy(of: air3, name: $0) }
        for profile in profiles { try store.save(profile) }

        let expected = [profiles[2], profiles[1], profiles[0]]
        XCTAssertEqual(store.own, expected)
        XCTAssertEqual(makeStore().own, expected)
        XCTAssertEqual(Set(try files().keys), Set(profiles.map { "\($0.id).json" }))
    }

    func testCopyOfACopyPointsAtTheBuiltInOriginal() throws {
        let store = makeStore()
        let first = store.copy(of: air3, name: "One")
        let second = store.copy(of: first, name: "Two")
        XCTAssertEqual(first.basedOn, "dji-air-3")
        XCTAssertEqual(second.basedOn, "dji-air-3")
        XCTAssertEqual(second.name, "Two")
        XCTAssertEqual(second.video, air3.video)
        XCTAssertEqual(Set([air3.id, first.id, second.id]).count, 3)
        XCTAssertTrue(ProfileStore.isOwnID(second.id))
        XCTAssertEqual(store.own, [], "a copy is stored by save only")
        XCTAssertEqual(try files(), [:])
    }

    func testSavingSelectsOnlyWhenAsked() throws {
        let store = makeStore()
        let first = store.copy(of: air3, name: "First"), second = store.copy(of: air3, name: "Second")
        try store.save(first, select: true)
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), first.id)
        try store.save(second)
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), first.id)

        var blank = second
        blank.name = ""
        XCTAssertThrowsError(try store.save(blank, select: true))
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), first.id, "a failed save selects nothing")
    }

    // MARK: Names of copies

    /// The app's texts in one language, whatever the simulator is set to.
    private func texts(_ language: String) throws -> Bundle {
        try XCTUnwrap(Bundle(path: XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))))
    }

    /// Stores own profiles with these names.
    private func makeStore(names: [String]) throws -> ProfileStore {
        let store = makeStore()
        for name in names { try store.save(store.copy(of: air3, name: name)) }
        return store
    }

    func testCopyNameTakesTheLowestFreeNumber() throws {
        for (language, word) in [("en", "copy"), ("de", "Kopie")] {
            let bundle = try texts(language)
            let store = makeStore()
            for expected in ["DJI Air 3 (\(word))", "DJI Air 3 (\(word) 2)", "DJI Air 3 (\(word) 3)"] {
                let name = store.copyName(for: "DJI Air 3", bundle: bundle)
                XCTAssertEqual(name, expected)
                try store.save(store.copy(of: air3, name: name))
            }
            // A gap is filled first.
            let second = try XCTUnwrap(store.own.first { $0.name == "DJI Air 3 (\(word) 2)" })
            try store.delete(id: second.id)
            XCTAssertEqual(store.copyName(for: "DJI Air 3", bundle: bundle), "DJI Air 3 (\(word) 2)")
        }
    }

    func testCopyOfACopyCountsOn() throws {
        for (language, word) in [("en", "copy"), ("de", "Kopie")] {
            let bundle = try texts(language)
            let one = "DJI Air 3 (\(word))", two = "DJI Air 3 (\(word) 2)"
            let store = try makeStore(names: [one])
            XCTAssertEqual(store.copyName(for: one, bundle: bundle), two)
            try store.save(store.copy(of: air3, name: two))
            for name in [one, two, "\(one) (\(word))"] {
                XCTAssertEqual(store.copyName(for: name, bundle: bundle), "DJI Air 3 (\(word) 3)", name)
            }
            for profile in store.own { try store.delete(id: profile.id) }
        }
    }

    /// Only the suffix of the current language counts; other endings are part of the name.
    func testCopyNameKeepsOtherEndings() throws {
        let bundle = try texts("en")
        let store = makeStore()
        for name in ["DJI Air 3 (Kopie)", "DJI Air 3 (2)", "DJI Air 3 (copy two)", "DJI Air 3 (copy )", "(copy)"] {
            XCTAssertEqual(store.copyName(for: name, bundle: bundle), "\(name) (copy)")
        }
    }

    /// Names of 40 characters stay valid and unique, and stored profiles keep their names.
    func testLongCopyNamesAreShortenedAndStayUnique() throws {
        for language in ["en", "de"] {
            let bundle = try texts(language)
            // The first two differ only at the end, which is cut off.
            let names = [String(repeating: "a", count: 40), String(repeating: "a", count: 39) + "b",
                         String(repeating: "a b ", count: 10) + "c", String(repeating: "👩‍🚀", count: 40)]
                .map { String($0.prefix(40)).trimmingCharacters(in: .whitespaces) }
            let store = try makeStore(names: names)
            var all = Set(names)
            for _ in 1...11 {
                for name in names {
                    let copy = store.copy(of: air3, name: store.copyName(for: name, bundle: bundle))
                    XCTAssertNoThrow(try copy.validate(), copy.name)
                    XCTAssertTrue(all.insert(copy.name).inserted, copy.name)
                    try store.save(copy)
                }
            }
            XCTAssertEqual(Set(store.own.map(\.name)), all)
            XCTAssertEqual(store.own.count, names.count * 12)
            for profile in store.own { try store.delete(id: profile.id) }
        }
    }

    // MARK: Ids

    private let uuid = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"

    func testSaveRejectsEveryOtherID() throws {
        let store = makeStore()
        for id in ["", "dji-air-3", uuid.lowercased(), "{\(uuid)}", "\(uuid) ", "../\(uuid)",
                   uuid.replacingOccurrences(of: "-", with: ""), "\(uuid).json"] {
            var profile = air3
            profile.id = id
            XCTAssertThrowsError(try store.save(profile), id) {
                XCTAssertEqual($0 as? ProfileStoreError, .invalidID, id)
            }
        }
        XCTAssertEqual(store.own, [])
        XCTAssertEqual(try files(), [:])
    }

    func testLoaderRejectsOtherIDsAndFileNames() throws {
        func file(id: String) throws -> Data {
            var profile = air3
            profile.id = id
            profile.name = "Impostor"
            return try profile.encoded()
        }
        let other = "00000000-0000-4000-8000-000000000001"
        try write(file(id: "dji-air-3"), as: "dji-air-3.json")
        try write(file(id: "dji-air-3"), as: "\(uuid).json")
        try write(file(id: uuid), as: "other.json")
        try write(file(id: other.replacingOccurrences(of: "0001", with: "000a")),
                  as: "\(other.replacingOccurrences(of: "0001", with: "000a")).json")
        try write(file(id: uuid), as: "\(uuid) 2.json")

        let store = makeStore()
        XCTAssertEqual(store.own, [])
        XCTAssertEqual(store.damagedFileCount, 5)
        XCTAssertEqual(store.newerFileCount, 0)
        XCTAssertEqual(store.selected(id: "dji-air-3").name, "DJI Air 3")
    }

    // MARK: Unreadable files

    func testUnreadableFilesAreCountedAndNeverTouched() throws {
        let store = makeStore()
        let good = store.copy(of: air3, name: "Good")
        try store.save(good)
        let damagedID = UUID().uuidString, invalidID = UUID().uuidString, newerID = UUID().uuidString
        try write(Data("{ \"schemaVersion\": 1, \"id\"".utf8), as: "\(damagedID).json")
        var invalid = air3
        invalid.id = invalidID
        invalid.video.frameRates = []
        try write(invalid.encoded(), as: "\(invalidID).json")
        try write(Data("{ \"schemaVersion\": 2, \"other\": true }".utf8), as: "\(newerID).json")
        try write(Data("not a profile".utf8), as: "notes.txt")
        let before = try files()

        let reloaded = makeStore()
        XCTAssertEqual(reloaded.own, [good])
        XCTAssertEqual(reloaded.damagedFileCount, 2)
        XCTAssertEqual(reloaded.newerFileCount, 1)
        for id in [damagedID, invalidID, newerID] {
            var profile = air3
            profile.id = id
            XCTAssertThrowsError(try reloaded.save(profile)) {
                XCTAssertEqual($0 as? ProfileStoreError, .unreadableFileExists)
            }
            try reloaded.delete(id: id)
        }
        XCTAssertEqual(reloaded.own, [good])
        XCTAssertEqual(try files(), before)
    }

    // MARK: Failed save

    func testInvalidProfileIsNotSaved() throws {
        let store = makeStore()
        let good = store.copy(of: air3, name: "Good")
        try store.save(good)
        let before = try files()

        var blank = good
        blank.name = "  "
        XCTAssertThrowsError(try store.save(blank)) {
            XCTAssertEqual($0 as? DroneProfileError, .invalidName(colorProfileID: nil))
        }
        var newer = good
        newer.schemaVersion = 2
        XCTAssertThrowsError(try store.save(newer)) {
            XCTAssertEqual($0 as? DroneProfileError, .newerSchemaVersion(2))
        }
        XCTAssertEqual(store.own, [good])
        XCTAssertEqual(try files(), before)
    }

    func testFailedWriteKeepsFileAndList() throws {
        let store = makeStore()
        let good = store.copy(of: air3, name: "Good")
        try store.save(good)
        defaults.set(good.id, forKey: Prefs.drone)
        let before = try files()

        try setFolderPermissions(0o500)
        var changed = good
        changed.name = "Changed"
        XCTAssertThrowsError(try store.save(changed))
        XCTAssertThrowsError(try store.save(store.copy(of: air3, name: "New"), select: true))
        XCTAssertThrowsError(try store.delete(id: good.id))
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), good.id, "still selected")
        XCTAssertEqual(store.own, [good])
        XCTAssertEqual(try files(), before)
    }

    // MARK: Deleting

    func testDeletingTheSelectedProfileSelectsItsOriginal() throws {
        let store = makeStore()
        let based = store.copy(of: air3, name: "Based")
        var foreign = store.copy(of: air3, name: "Foreign")
        foreign.basedOn = "unknown-drone"
        try store.save(based)
        try store.save(foreign)

        defaults.set(based.id, forKey: Prefs.drone)
        try store.delete(id: based.id)
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), "dji-air-3")
        XCTAssertEqual(store.own, [foreign])

        defaults.set(foreign.id, forKey: Prefs.drone)
        try store.delete(id: foreign.id)
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), "dji-mini-5-pro")
        XCTAssertEqual(store.own, [])
        XCTAssertEqual(try files(), [:])
    }

    func testDeletingAnotherProfileKeepsTheSelection() throws {
        let store = makeStore()
        let kept = store.copy(of: air3, name: "Kept"), other = store.copy(of: air3, name: "Other")
        try store.save(kept)
        try store.save(other)
        defaults.set(kept.id, forKey: Prefs.drone)
        try store.delete(id: other.id)
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), kept.id)
        XCTAssertEqual(store.own, [kept])
    }

    // MARK: Lookup

    /// An edit reaches the meter at once: Normal goes from 6400 to 800 and the meter follows.
    func testSavingTheSelectedProfileChangesTheRecommendation() throws {
        let store = makeStore()
        var profile = store.copy(of: air3, name: "Mine")
        try store.save(profile)
        func iso() throws -> Double {
            try XCTUnwrap(Exposure.recommend(ev: 0, ownedStops: [], fps: 25, profile: store.selected(id: profile.id),
                                             colorProfileID: "normal", aperture: 1.7)).ideal.iso
        }
        XCTAssertGreaterThan(try iso(), 800)

        let notified = expectation(description: "views are told")
        withObservationTracking { _ = store.selected(id: profile.id) } onChange: { notified.fulfill() }
        profile.video.colorProfiles[0].isoMax = 800
        try store.save(profile)
        wait(for: [notified], timeout: 10)
        XCTAssertEqual(store.selected(id: profile.id), profile)
        XCTAssertEqual(try iso(), 800)
    }

    func testMissingOrDamagedStoredProfileGivesTheDefaultAndIsKept() throws {
        defaults.set(uuid, forKey: Prefs.drone)
        XCTAssertEqual(makeStore().selected(id: uuid).id, "dji-mini-5-pro")
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), uuid)

        try write(Data("{".utf8), as: "\(uuid).json")
        let store = makeStore()
        XCTAssertEqual(store.damagedFileCount, 1)
        XCTAssertEqual(store.selected(id: uuid).id, "dji-mini-5-pro")
        XCTAssertEqual(defaults.string(forKey: Prefs.drone), uuid)
    }

    // MARK: Hint

    func testOwnProfileHintNamesTheOriginal() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "de", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))
        let key = "Own profile, based on %@. Compare the values with your flight app."
        let german = "Eigenes Profil, Vorlage: %@. Vergleiche die Werte mit deiner Flug-App."
        let plainKey = "Own profile. Compare the values with your flight app."
        let plainGerman = "Eigenes Profil. Vergleiche die Werte mit deiner Flug-App."
        XCTAssertEqual(bundle.localizedString(forKey: key, value: nil, table: nil), german)
        XCTAssertEqual(bundle.localizedString(forKey: plainKey, value: nil, table: nil), plainGerman)

        var copy = makeStore().copy(of: air3, name: "Mine")
        let hint = try XCTUnwrap(copy.ownProfileHint)
        XCTAssertTrue([key, german].map { String(format: $0, "DJI Air 3") }.contains(hint), hint)
        for basedOn in [nil, "unknown-drone"] {
            copy.basedOn = basedOn
            XCTAssertTrue([plainKey, plainGerman].contains(try XCTUnwrap(copy.ownProfileHint)))
        }
        XCTAssertNil(air3.ownProfileHint)
    }
}
