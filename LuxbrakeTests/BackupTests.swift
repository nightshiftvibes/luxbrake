import CryptoKit
import SwiftData
import XCTest
@testable import Luxbrake

/// The backup file and the restore rules. Every "phone" has its own
/// temporary folder, defaults and in-memory filter store.
@MainActor
final class BackupTests: XCTestCase {
    /// An app installation of its own.
    @MainActor
    private final class Phone {
        let folder: URL
        let suite = "BackupTests-\(UUID().uuidString)"
        let defaults: UserDefaults
        let container: ModelContainer
        let store: ProfileStore
        var context: ModelContext { container.mainContext }

        init(in root: URL) throws {
            folder = root.appending(path: suite, directoryHint: .isDirectory)
            defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            container = try ModelContainer(for: NDFilter.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            store = ProfileStore(directory: folder, defaults: defaults)
        }

        func own(_ stops: Int, _ brand: String = "", polarizer: Bool = false, at date: Double = 788_000_000.123456) {
            let filter = NDFilter(stops: stops, brand: brand, isPolarizer: polarizer)
            filter.createdAt = Date(timeIntervalSinceReferenceDate: date)
            context.insert(filter)
        }

        /// What is saved, read through a context of its own.
        func filters() throws -> [Backup.Filter] {
            try ModelContext(container).fetch(FetchDescriptor<NDFilter>()).map { Backup.Filter($0) }
                .sorted { ($0.stops, $0.brand, $0.createdAt) < ($1.stops, $1.brand, $1.createdAt) }
        }

        func put(_ data: Data, as name: String) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: name))
            store.load()
        }

        func files() throws -> [String: Data] {
            guard FileManager.default.fileExists(atPath: folder.path) else { return [:] }
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .reduce(into: [:]) { $0[$1.lastPathComponent] = try Data(contentsOf: $1) }
        }

        func settings() -> [String: Any] { defaults.persistentDomain(forName: suite) ?? [:] }

        func restore(_ contents: Backup.Contents,
                     save: (ModelContext) throws -> Void = { try $0.save() }) throws -> Backup.Outcome {
            try Backup.restore(contents, profiles: store, context: context, defaults: defaults, save: save)
        }
    }

    private struct TestError: Error {}

    private var root: URL!
    private var phones: [Phone] = []
    private let now = Date(timeIntervalSince1970: 1_767_268_800.75)
    private let ids = ["00000000-0000-4000-8000-00000000000A", "00000000-0000-4000-8000-00000000000B",
                       "00000000-0000-4000-8000-00000000000C"]
    private let newer = Data(#"{"schemaVersion": 2, "other": true}"#.utf8)

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BackupTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for phone in phones { phone.defaults.removePersistentDomain(forName: phone.suite) }
        phones = []
        try FileManager.default.removeItem(at: root)
    }

    private func makePhone() throws -> Phone {
        let phone = try Phone(in: root)
        phones.append(phone)
        return phone
    }

    /// A valid profile file with a field this app does not know.
    private func profile(_ id: String, size: Int? = nil) throws -> Data {
        var profile = DroneProfile.miniFivePro
        profile.id = id
        profile.name = "Mine"
        var data = Data(#"{"futureField": {"kept": 1.50}, "#.utf8) + (try profile.encoded()).dropFirst()
        if let size { data += Data(repeating: UInt8(ascii: " "), count: size - data.count) }
        return data
    }

    private func write(_ phone: Phone, to url: URL? = nil,
                       store: (Data, URL) throws -> Void = { try $0.write(to: $1) }) throws -> (url: URL, contents: Backup.Contents) {
        let url = url ?? root.appending(path: "\(UUID().uuidString).luxbrake")
        let filters = try phone.context.fetch(FetchDescriptor<NDFilter>()).map { Backup.Filter($0) }
        let contents = try Backup.write(filters: filters, profileFolder: phone.folder, settings: .init(from: phone.defaults),
                                        app: "0.1", to: url, now: now, store: store)
        return (url, contents)
    }

    // MARK: Files made without the app's writer

    private typealias Record = (name: Data, data: Data)

    private func record(_ name: String, _ data: Data) -> Record { (Data(name.utf8), data) }
    private func record(_ name: String, _ json: String) -> Record { record(name, Data(json.utf8)) }

    private let manifest = #"{"created": "2026-01-01T12:00:00Z", "app": "0.1"}"#
    private var minimal: [Record] { [record("manifest.json", manifest), record("filters.json", "[]")] }

    /// A file with a correct checksum, so that a refusal has another reason.
    private func file(_ records: [Record], version: UInt8 = 1, extra: Data = Data()) -> Data {
        var file = Data("LUXBRAKE-BACKUP\n".utf8) + [0, 0, 0, version]
        for (name, data) in records {
            file += [UInt8(name.count >> 8), UInt8(name.count & 255)]
            file += [24, 16, 8, 0].map { UInt8(data.count >> $0 & 255) }
            file += name + data
        }
        file += extra
        return file + Data(SHA256.hash(data: file))
    }

    private func check(_ data: Data) throws -> Backup.Contents {
        let url = root.appending(path: "check.luxbrake")
        try data.write(to: url)
        return try Backup.check(url, now: now)
    }

    private func failure(_ data: Data) -> Backup.Failure? {
        do { _ = try check(data); return nil } catch { return error as? Backup.Failure }
    }

    // MARK: Round trip

    private func makeFullPhone() throws -> Phone {
        let phone = try makePhone()
        try phone.put(profile(ids[0]), as: "\(ids[0]).json")
        try phone.put(newer, as: "\(ids[1]).json")
        phone.own(3)
        phone.own(3, at: 788_000_001.7)
        phone.own(6, "Müster", polarizer: true)
        try phone.context.save()
        phone.defaults.set(ids[0], forKey: Prefs.drone)
        phone.defaults.set(60.0, forKey: Prefs.fps)
        phone.defaults.set("hlg", forKey: Prefs.profile)
        phone.defaults.set(0.0, forKey: Prefs.aperture)
        phone.defaults.set(true, forKey: Prefs.isoThirdStops)
        phone.defaults.set(true, forKey: Prefs.sunMode)
        return phone
    }

    func testRoundTripIntoAnEmptyApp() throws {
        let old = try makeFullPhone(), new = try makePhone()
        let backup = try write(old)
        XCTAssertEqual(backup.contents.profiles.map(\.id), [ids[0], ids[1]], "a newer profile is in the file")
        let contents = try Backup.check(backup.url)
        XCTAssertEqual(contents, backup.contents)
        XCTAssertEqual(contents.created, Date(timeIntervalSince1970: 1_767_268_800))

        XCTAssertEqual(try new.restore(contents), .init(profilesAdded: 1, profilesNewer: 1, filtersAdded: 3, settingsApplied: true))
        XCTAssertEqual(try new.files(), ["\(ids[0]).json": try profile(ids[0])], "byte for byte, same id")
        XCTAssertEqual(new.store.own.map(\.id), [ids[0]])
        XCTAssertEqual(try new.filters(), try old.filters())
        XCTAssertEqual(new.settings() as NSDictionary, old.settings() as NSDictionary)
    }

    func testRestoringAgainChangesNothing() throws {
        let old = try makeFullPhone(), new = try makePhone()
        let contents = try Backup.check(write(old).url)
        _ = try new.restore(contents)
        for phone in [old, new] {
            phone.defaults.set(25.0, forKey: Prefs.fps)
            let files = try phone.files(), filters = try phone.filters(), settings = phone.settings()
            XCTAssertEqual(try phone.restore(contents), .init(profilesKnown: 1, profilesNewer: 1, filtersKnown: 3))
            XCTAssertEqual(try phone.files(), files)
            XCTAssertEqual(try phone.filters(), filters)
            XCTAssertEqual(phone.settings() as NSDictionary, settings as NSDictionary)
        }
    }

    func testEmptyApp() throws {
        let backup = try write(makePhone())
        XCTAssertEqual(backup.contents, .init(created: Date(timeIntervalSince1970: 1_767_268_800), app: "0.1",
                                              settings: .init(), filters: [], profiles: []))
        XCTAssertEqual(try makePhone().restore(Backup.check(backup.url)), .init())
    }

    /// A file of version 1 made without the app's writer. Every later version must
    /// restore it: never change the file or these expectations.
    func testGoldenFile() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "backup-v1", withExtension: "luxbrake"))
        let contents = try Backup.check(url)
        XCTAssertEqual(contents.created, Date(timeIntervalSince1970: 1_767_268_800))
        XCTAssertEqual(contents.app, "0.1")
        let phone = try makePhone()
        XCTAssertEqual(try phone.restore(contents), .init(profilesAdded: 1, profilesNewer: 1, filtersAdded: 3, settingsApplied: true))
        let id = "3F2504E0-4F89-41D3-9A0C-0305E82C3301"
        XCTAssertEqual(phone.store.selected(id: id).name, "Golden camera")
        XCTAssertTrue(String(decoding: try XCTUnwrap(phone.files()["\(id).json"]), as: UTF8.self).contains("futureField"))
        XCTAssertEqual(try phone.filters(), [
            .init(stops: 3, createdAt: 788_000_000.123456), .init(stops: 3, createdAt: 788_000_001.5),
            .init(stops: 6, brand: "Müster & Söhne", isPolarizer: true, createdAt: 788_000_002.25),
        ])
        XCTAssertEqual(phone.settings() as NSDictionary, [
            "drone": id, "fps": 60.0, "profile": "dlog", "aperture": 5.6, "isoThirdStops": true, "sunMode": true,
        ] as NSDictionary)
    }

    /// The writer's bytes against the layout written by hand: files people already have depend on it.
    func testWrittenLayout() throws {
        let phone = try makePhone()
        phone.own(3, at: 788_000_000.5)
        try phone.put(profile(ids[0]), as: "\(ids[0]).json")
        XCTAssertEqual(try Data(contentsOf: write(phone).url), file([
            record("manifest.json", #"{"app":"0.1","created":"2026-01-01T12:00:00Z","settings":{}}"#),
            record("filters.json", #"[{"brand":"","createdAt":788000000.5,"isPolarizer":false,"stops":3}]"#),
            record("profiles/\(ids[0]).json", try profile(ids[0])),
        ]))
    }

    func testOnlyTheSixSettingsAreInTheFile() throws {
        let phone = try makeFullPhone()
        for key in [Prefs.calibration, Prefs.source, Prefs.droneShutter, Prefs.droneISO, Prefs.droneFilter, Prefs.scene] {
            phone.defaults.set(0.77, forKey: key)
        }
        let file = try Data(contentsOf: write(phone).url)
        let head = Backup.magic.count + 4, start = head + 6 + "manifest.json".count
        let length = file[(head + 2)..<(head + 6)].reduce(0) { $0 << 8 | Int($1) }
        let json = try JSONSerialization.jsonObject(with: file[start..<(start + length)])
        let manifest = try XCTUnwrap(json as? [String: Any])
        XCTAssertEqual(Set(manifest.keys), ["created", "app", "settings"])
        XCTAssertEqual(Set(try XCTUnwrap(manifest["settings"] as? [String: Any]).keys),
                       ["drone", "fps", "profile", "aperture", "isoThirdStops", "sunMode"])
        XCTAssertNil(file.range(of: Data("calibration".utf8)))
    }

    /// The safety hint belongs to the phone: not in the file, and a restore neither confirms nor resets it.
    func testTheSafetyHintIsNoPartOfABackup() throws {
        let key = Prefs.safetyHintConfirmed
        let old = try makeFullPhone()
        let without = try write(old)
        old.defaults.set(true, forKey: key)
        let with = try write(old)
        XCTAssertEqual(try Data(contentsOf: with.url), try Data(contentsOf: without.url))

        let new = try makePhone()
        XCTAssertTrue(try new.restore(with.contents).settingsApplied)
        XCTAssertNil(new.defaults.object(forKey: key))
        let confirmed = try makePhone()
        confirmed.defaults.set(true, forKey: key)
        XCTAssertTrue(try confirmed.restore(without.contents).settingsApplied)
        XCTAssertEqual(confirmed.defaults.object(forKey: key) as? Bool, true)
    }

    // MARK: Writing

    func testDamagedAndOversizedEntriesAreLeftOutAndCounted() throws {
        let phone = try makePhone()
        try phone.put(profile(ids[0], size: Backup.maxProfileSize), as: "\(ids[0]).json")
        try phone.put(profile(ids[1], size: Backup.maxProfileSize + 1), as: "\(ids[1]).json")
        try phone.put(Data("{".utf8), as: "\(ids[2]).json")
        try phone.put(newer, as: "other.json")
        try phone.put(Data("text".utf8), as: "notes.txt")
        phone.own(4, String(repeating: "x", count: 1200))
        phone.own(5, String(repeating: "x", count: 1000))
        phone.own(31)
        let contents = try write(phone).contents
        XCTAssertEqual(contents.profiles.map(\.id), [ids[0]])
        XCTAssertEqual(contents.profilesLeftOut, 3)
        XCTAssertEqual(contents.filters.map(\.stops), [5])
        XCTAssertEqual(contents.filtersLeftOut, 2)
    }

    func testAnExistingFileIsNeverTouched() throws {
        let url = root.appending(path: "mine.luxbrake"), mine = Data("mine".utf8)
        try mine.write(to: url)
        XCTAssertThrowsError(try write(makeFullPhone(), to: url)) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteFileExists)
        }
        XCTAssertEqual(try Data(contentsOf: url), mine)
    }

    func testAFileThatDoesNotReadBackIsRemoved() throws {
        let phone = try makeFullPhone()
        let url = root.appending(path: "bad.luxbrake")
        XCTAssertThrowsError(try write(phone, to: url) { try $0.dropLast().write(to: $1) }) {
            XCTAssertEqual($0 as? Backup.Failure, .notWritten)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        // A valid file with other content.
        let other = file(minimal)
        XCTAssertThrowsError(try write(phone, to: url) { try other.write(to: $1) }) {
            XCTAssertEqual($0 as? Backup.Failure, .notWritten)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// Everything at its limit at once: the file passes its own check, or none is made.
    func testAPhoneAtEveryLimit() throws {
        let phone = try makePhone()
        try FileManager.default.createDirectory(at: phone.folder, withIntermediateDirectories: true)
        for n in 0..<201 {
            let id = "00000000-0000-4000-8000-" + String(format: "%012X", n)
            try profile(id, size: Backup.maxProfileSize).write(to: phone.folder.appending(path: "\(id).json"))
        }
        func filters(_ brand: String) -> [Backup.Filter] {
            (0..<1001).map { _ in .init(stops: 30, brand: brand, isPolarizer: true, createdAt: 788_000_000.123456) }
        }
        let url = root.appending(path: "full.luxbrake")
        func write(_ brand: String) throws -> Backup.Contents {
            try? FileManager.default.removeItem(at: url)
            return try Backup.write(filters: filters(brand), profileFolder: phone.folder, settings: .init(), app: "0.1", to: url, now: now)
        }

        var contents = try write("")
        XCTAssertEqual(contents.filters.count, 1000)
        XCTAssertEqual(contents.filtersLeftOut, 1)
        XCTAssertGreaterThan(contents.profiles.count, 50)
        XCTAssertEqual(contents.profiles.count + contents.profilesLeftOut, 201)
        XCTAssertEqual(try Backup.check(url).profiles, contents.profiles)
        XCTAssertGreaterThan(try Data(contentsOf: url).count, Backup.maxFileSize - Backup.maxProfileSize - 100)

        contents = try write(String(repeating: "😀", count: 1000))
        XCTAssertEqual(contents.filters.count, 1000)
        XCTAssertEqual(try Backup.check(url).filters, contents.filters)

        // Six bytes each in JSON: the filters alone do not fit.
        XCTAssertThrowsError(try write(String(repeating: "\u{1}", count: 1000))) {
            XCTAssertEqual($0 as? Backup.Failure, .tooLarge)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// With 64 KB each the file is full first, so small profiles reach this limit.
    func testAtMost200ProfilesAreWritten() throws {
        let phone = try makePhone()
        try FileManager.default.createDirectory(at: phone.folder, withIntermediateDirectories: true)
        for n in 0..<201 {
            let id = "00000000-0000-4000-8000-" + String(format: "%012X", n)
            try profile(id).write(to: phone.folder.appending(path: "\(id).json"))
        }
        let backup = try write(phone)
        XCTAssertEqual(backup.contents.profiles.count, 200)
        XCTAssertEqual(backup.contents.profilesLeftOut, 1)
        XCTAssertEqual(try Backup.check(backup.url).profiles, backup.contents.profiles)
    }

    // MARK: Checking

    func testStructuralErrorsRefuseTheFile() throws {
        XCTAssertNil(failure(file(minimal)))
        XCTAssertNil(failure(file(minimal.reversed())), "any order")
        XCTAssertNil(failure(file(minimal + [record("future.bin", "x")])), "unknown records are skipped")

        let good = file(minimal)
        XCTAssertEqual(failure(Data()), .notABackup)
        XCTAssertEqual(failure(Data("some other file".utf8)), .notABackup)
        XCTAssertEqual(failure(good.prefix(18)), .damaged, "ends in the version")
        XCTAssertEqual(failure(good.prefix(30)), .damaged)
        XCTAssertEqual(failure(good.dropLast()), .damaged)
        var flipped = good
        flipped[60] ^= 1
        XCTAssertEqual(failure(flipped), .damaged)
        XCTAssertEqual(failure(file(minimal, version: 0)), .damaged)

        let bad: [String: [Record]] = [
            "no manifest": [minimal[1]],
            "no filters": [minimal[0]],
            "unreadable manifest": [record("manifest.json", "{"), minimal[1]],
            "no date": [record("manifest.json", #"{"app": "0.1"}"#), minimal[1]],
            "no app": [record("manifest.json", #"{"created": "2026-01-01T12:00:00Z"}"#), minimal[1]],
            "filters are no list": [minimal[0], record("filters.json", "{}")],
            "empty record": minimal + [record("future.bin", "")],
            "empty name": minimal + [record("", "x")],
            "name is not UTF-8": minimal + [(Data([0xFF, 0xFE]), Data("x".utf8))],
            "two manifests": minimal + [minimal[0]],
            "two filter lists": minimal + [minimal[1]],
            "two unknown records": minimal + [record("future.bin", "x"), record("future.bin", "y")],
        ]
        for (reason, records) in bad { XCTAssertEqual(failure(file(records)), .damaged, reason) }
        XCTAssertEqual(failure(file(minimal, extra: Data([0, 1, 0]))), .damaged, "bytes left over")
        XCTAssertEqual(failure(file(minimal, extra: Data([0, 1, 0, 0, 0, 9, 65, 65]))), .damaged, "record longer than the file")
    }

    /// A flipped byte that leaves the content valid.
    func testChecksumAloneRefusesTheFile() throws {
        var data = file(minimal + [record("future.bin", "x")])
        XCTAssertNil(failure(data))
        data[data.count - 33] = UInt8(ascii: "y") // The byte before the checksum.
        XCTAssertEqual(failure(data), .damaged)
    }

    func testMaliciousNamesRefuseTheFile() throws {
        let id = ids[0]
        XCTAssertEqual(try check(file(minimal + [record("profiles/\(id).json", try profile(id))])).profiles.count, 1)
        for name in ["profiles/../x.json", "profiles/", "profiles/\(id)", "profiles/\(id).JSON", "profiles/\(id.lowercased()).json",
                     "profiles/dji-air-3.json", "profiles/../\(id).json", "profiles/a/\(id).json", "profiles/\(id).json/x",
                     "profiles/{\(id)}.json", "profiles/\u{301}\(id).json", "profiles/\(id).json\0"] {
            XCTAssertEqual(failure(file(minimal + [record(name, try profile(id))])), .damaged, name)
        }
    }

    func testNewerVersionAndSize() throws {
        XCTAssertEqual(failure(file(minimal, version: 2)), .newerVersion)
        XCTAssertEqual(failure(file(minimal, version: 2).dropLast()), .newerVersion, "before the checksum")
        let rest = Backup.maxFileSize - file(minimal + [record("pad", "")]).count
        let full = file(minimal + [record("pad", Data(count: rest))])
        XCTAssertEqual(full.count, Backup.maxFileSize)
        XCTAssertNil(failure(full))
        XCTAssertEqual(failure(file(minimal + [record("pad", Data(count: rest + 1))])), .tooLarge)
        XCTAssertEqual(failure(file(minimal + [record("pad", Data(count: rest + 1))], version: 2)), .newerVersion)
        XCTAssertEqual(failure(Data(count: Backup.maxFileSize + 1)), .notABackup)
    }

    func testSingleBadProfilesAreLeftOutAndCounted() throws {
        let contents = try check(file(minimal + [
            record("profiles/\(ids[0]).json", try profile(ids[1])), // another id
            record("profiles/\(ids[1]).json", "{"),
            record("profiles/\(ids[2]).json", try profile(ids[2])),
            record("profiles/\(UUID().uuidString).json", newer),
            record("profiles/00000000-0000-4000-8000-00000000000D.json",
                   try profile("00000000-0000-4000-8000-00000000000D", size: Backup.maxProfileSize + 1)),
        ]))
        let phone = try makePhone()
        XCTAssertEqual(try phone.restore(contents), .init(profilesAdded: 1, profilesLeftOut: 3, profilesNewer: 1))
        XCTAssertEqual(Array(try phone.files().keys), ["\(ids[2]).json"])
    }

    func testEntriesAfterTheLimitAreLeftOutAndCounted() throws {
        let profiles = try (0..<201).map { n in
            let id = "00000000-0000-4000-8000-" + String(format: "%012X", n)
            return record("profiles/\(id).json", try profile(id))
        }
        let list = "[" + Array(repeating: #"{"stops": 3}"#, count: 1001).joined(separator: ",") + "]"
        let contents = try check(file([minimal[0], record("filters.json", list)] + profiles))
        XCTAssertEqual(contents.profiles.count, 200)
        XCTAssertEqual(contents.profilesLeftOut, 1)
        XCTAssertEqual(contents.filters.count, 1000)
        XCTAssertEqual(contents.filtersLeftOut, 1)
    }

    func testBrokenFilterEntriesAreLeftOutAndCounted() throws {
        func text(_ count: Int, _ character: String = "x") -> String { String(repeating: character, count: count) }
        let twoScalars = "e\u{323}\u{301}" // One character, 5 bytes.
        let list = [
            #"{"stops": 1}"#, #"{"stops": 30, "brand": "\#(text(1000, "😀"))", "isPolarizer": true, "createdAt": 1.5}"#,
            #"{"stops": 2, "createdAt": 9e99}"#, #"{"stops": 2, "createdAt": -1e9}"#,
            // Broken from here on.
            #"{"stops": 0}"#, #"{"stops": 31}"#, #"{"stops": 2.5}"#, #"{"stops": "3"}"#, #"{"brand": "x"}"#, "3", "null",
            #"{"stops": 3, "brand": 4}"#, #"{"stops": 3, "isPolarizer": 1}"#, #"{"stops": 3, "createdAt": "now"}"#,
            #"{"stops": 3, "brand": "\#(text(1001))"}"#, #"{"stops": 3, "brand": "\#(text(801, twoScalars))"}"#,
        ]
        let contents = try check(file([minimal[0], record("filters.json", "[" + list.joined(separator: ",") + "]")]))
        let date = now.timeIntervalSinceReferenceDate
        XCTAssertEqual(contents.filters, [
            .init(stops: 1, createdAt: date), .init(stops: 30, brand: text(1000, "😀"), isPolarizer: true, createdAt: 1.5),
            .init(stops: 2, createdAt: date), .init(stops: 2, createdAt: date),
        ])
        XCTAssertEqual(contents.filtersLeftOut, 12)
        XCTAssertEqual(try makePhone().restore(contents).filtersLeftOut, 12)
    }

    // MARK: Restoring

    func testOnlyTheShortfallOfFiltersIsAdded() throws {
        func contents(_ stops: [Int]) -> Backup.Contents {
            .init(created: now, app: "0.1", settings: .init(), filters: stops.map { .init(stops: $0, createdAt: 700_000_000) }, profiles: [])
        }
        let phone = try makePhone()
        phone.own(3)
        XCTAssertEqual(try phone.restore(contents([3, 3])), .init(filtersAdded: 1, filtersKnown: 1))
        XCTAssertEqual(try phone.filters().map(\.stops), [3, 3])

        let tapped = try makePhone()
        tapped.own(3)
        tapped.own(4)
        XCTAssertEqual(try tapped.restore(contents([3, 4, 6])), .init(filtersAdded: 1, filtersKnown: 2))
        XCTAssertEqual(try tapped.filters().map(\.stops), [3, 4, 6])

        // Brand and polarizer make another filter.
        let branded = try makePhone()
        branded.own(3, "A")
        branded.own(3, polarizer: true)
        XCTAssertEqual(try branded.restore(contents([3])), .init(filtersAdded: 1))
    }

    /// What a phone has, what a file holds, and what the question then says and the restore does.
    private struct Case {
        var name: String
        var phone: [Int] = []
        var phoneProfiles: [String] = []
        /// Other files on the phone, by id.
        var otherFiles: [String: Data] = [:]
        var stops: [Int] = []
        var profiles: [String] = []
        var newerProfiles: [String] = []
        var profilesLeftOut = 0
        var filtersLeftOut = 0
        var outcome: Backup.Outcome
        var question: Backup.Outcome.Question
    }

    private var cases: [Case] {
        [
            Case(name: "the same three", phone: [4, 6, 7], stops: [4, 6, 7],
                 outcome: .init(filtersKnown: 3), question: .allThere),
            Case(name: "two of three missing", phone: [4, 6, 7], stops: [3, 5, 6],
                 outcome: .init(filtersAdded: 2, filtersKnown: 1), question: .restore),
            Case(name: "twice in the file, once on the phone", phone: [4], stops: [4, 4],
                 outcome: .init(filtersAdded: 1, filtersKnown: 1), question: .restore),
            Case(name: "the rest needs a newer app", phone: [4, 6, 7], stops: [4, 6, 7], newerProfiles: [ids[0]],
                 outcome: .init(profilesNewer: 1, filtersKnown: 3), question: .nothingToAdd),
            Case(name: "a profile is damaged", phone: [4], stops: [4], profilesLeftOut: 1,
                 outcome: .init(profilesLeftOut: 1, filtersKnown: 1), question: .nothingToAdd),
            Case(name: "a filter is damaged", phone: [4], stops: [4], filtersLeftOut: 2,
                 outcome: .init(filtersKnown: 1, filtersLeftOut: 2), question: .nothingToAdd),
            Case(name: "an empty backup", phone: [4], outcome: .init(), question: .nothingToAdd),
            Case(name: "settings only, empty phone", outcome: .init(settingsApplied: true), question: .restore),
            Case(name: "own profiles, mixed", phone: [3], phoneProfiles: [ids[0]], stops: [3, 8], profiles: [ids[0], ids[1]],
                 newerProfiles: [ids[2]], outcome: .init(profilesAdded: 1, profilesKnown: 1, profilesNewer: 1, filtersAdded: 1, filtersKnown: 1),
                 question: .restore),
            Case(name: "only profiles, all there", phoneProfiles: [ids[0]], profiles: [ids[0]],
                 outcome: .init(profilesKnown: 1), question: .allThere),
            Case(name: "a profile was edited on the phone", otherFiles: [ids[0]: edited(ids[0])], profiles: [ids[0]],
                 outcome: .init(profilesKnown: 1, profilesDiffering: 1), question: .nothingToAdd),
            Case(name: "the file on the phone is damaged", phone: [3], phoneProfiles: [ids[1]], otherFiles: [ids[0]: Data("{".utf8)],
                 stops: [3], profiles: [ids[0], ids[1]],
                 outcome: .init(profilesKnown: 2, profilesDiffering: 1, filtersKnown: 1), question: .nothingToAdd),
            Case(name: "one edited, one filter missing", otherFiles: [ids[0]: edited(ids[0])], stops: [3], profiles: [ids[0]],
                 outcome: .init(profilesKnown: 1, profilesDiffering: 1, filtersAdded: 1), question: .restore),
            Case(name: "only a profile is missing", phone: [3], stops: [3], profiles: [ids[1]],
                 outcome: .init(profilesAdded: 1, filtersKnown: 1), question: .restore),
        ]
    }

    /// A valid profile that is not the one in the file.
    private func edited(_ id: String) -> Data {
        var profile = DroneProfile.miniFivePro
        profile.id = id
        profile.name = "Changed"
        return (try? profile.encoded()) ?? Data()
    }

    /// The phone of a case with its filters saved, and the contents of its file.
    private func setUp(_ test: Case) throws -> (Phone, Backup.Contents) {
        let phone = try makePhone()
        for stops in test.phone { phone.own(stops) }
        try phone.context.save()
        for id in test.phoneProfiles { try phone.put(profile(id), as: "\(id).json") }
        for (id, data) in test.otherFiles { try phone.put(data, as: "\(id).json") }
        return (phone, .init(
            created: now, app: "0.1", settings: .init(fps: 60),
            filters: test.stops.map { .init(stops: $0, createdAt: 700_000_000) },
            profiles: try test.profiles.map { .init(id: $0, data: try profile($0), needsNewerApp: false) }
                + test.newerProfiles.map { .init(id: $0, data: newer, needsNewerApp: true) },
            filtersLeftOut: test.filtersLeftOut, profilesLeftOut: test.profilesLeftOut))
    }

    func testThePreviewIsWhatTheRestoreDoes() throws {
        for test in cases {
            let (phone, contents) = try setUp(test)
            let preview = try Backup.plan(contents, profiles: phone.store, context: phone.context).outcome
            XCTAssertEqual(preview, test.outcome, test.name)
            let filters = try phone.filters().count, files = try phone.files().count
            XCTAssertEqual(try phone.restore(contents), preview, test.name)
            XCTAssertEqual(try phone.filters().count, filters + preview.filtersAdded, test.name)
            XCTAssertEqual(try phone.files().count, files + preview.profilesAdded, test.name)
            XCTAssertEqual(phone.settings().isEmpty, !preview.settingsApplied, test.name)
        }
    }

    func testThePreviewChangesNothing() throws {
        for test in cases {
            let (phone, contents) = try setUp(test)
            phone.own(9) // Tapped just before, not saved yet.
            let filters = try phone.filters(), files = try phone.files(), own = phone.store.own
            _ = try Backup.plan(contents, profiles: phone.store, context: phone.context)
            XCTAssertTrue(phone.context.hasChanges, "the user's own change is not saved either, \(test.name)")
            XCTAssertEqual(phone.context.insertedModelsArray.count, 1, test.name)
            XCTAssertEqual(try phone.filters(), filters, test.name)
            XCTAssertEqual(try phone.files(), files, test.name)
            XCTAssertEqual(phone.store.own, own, test.name)
            XCTAssertEqual(phone.settings().count, 0, test.name)
        }
    }

    /// The question names the state of the phone when it was asked; the restore counts again.
    func testTheRestoreComparesAgain() throws {
        let (phone, contents) = try setUp(cases[1])
        XCTAssertEqual(try Backup.plan(contents, profiles: phone.store, context: phone.context).outcome.filtersAdded, 2)
        phone.own(3)
        XCTAssertEqual(try phone.restore(contents), .init(filtersAdded: 1, filtersKnown: 2))
    }

    /// Never "all there" when something of the file was left out.
    func testTheQuestionFitsTheOutcome() {
        for test in cases { XCTAssertEqual(test.outcome.question, test.question, test.name) }
    }

    func testOwnFiltersOutsideTheLimitsStay() throws {
        let phone = try makePhone()
        phone.own(31)
        phone.own(4, String(repeating: "x", count: 1200))
        phone.own(3)
        let contents = try Backup.check(write(phone).url)
        XCTAssertEqual(contents.filters.map(\.stops), [3])
        XCTAssertEqual(try phone.restore(contents), .init(filtersKnown: 1))
        XCTAssertEqual(try phone.filters().map(\.stops), [3, 4, 31])
    }

    /// Also for contents that did not come from `check`.
    func testRestoreEnforcesTheLimitsItself() throws {
        let filters = Array(repeating: Backup.Filter(stops: 3, createdAt: 1), count: 1001) + [.init(stops: 31, createdAt: 1)]
        let phone = try makePhone()
        let outcome = try phone.restore(.init(created: now, app: "0.1", settings: .init(fps: 1001, sunMode: true),
                                              filters: filters, profiles: [], filtersLeftOut: 1))
        XCTAssertEqual(outcome, .init(filtersAdded: 1000, filtersLeftOut: 3, settingsApplied: true))
        XCTAssertEqual(phone.settings() as NSDictionary, ["sunMode": true])
    }

    func testExistingProfileFilesStay() throws {
        let contents = try check(file(minimal + [record("profiles/\(ids[0]).json", try profile(ids[0])),
                                                 record("profiles/\(ids[1]).json", try profile(ids[1]))]))
        let phone = try makePhone()
        var changed = DroneProfile.miniFivePro
        changed.id = ids[0]
        changed.name = "Changed"
        try phone.store.save(changed)
        try phone.put(Data("{".utf8), as: "\(ids[1]).json")
        let before = try phone.files()
        XCTAssertEqual(try phone.restore(contents), .init(profilesKnown: 2, profilesDiffering: 2))
        XCTAssertEqual(try phone.files(), before)
    }

    func testSettingsOnlyWithoutOwnData() throws {
        let contents = Backup.Contents(created: now, app: "0.1", settings: .init(fps: 60), filters: [], profiles: [])
        let empty = try makePhone(), withFilter = try makePhone(), withDamagedFile = try makePhone(), withNewerFile = try makePhone()
        let withProfile = try makePhone()
        try withProfile.put(profile(ids[0]), as: "\(ids[0]).json")
        withFilter.own(3)
        try withDamagedFile.put(Data("{".utf8), as: "\(ids[0]).json")
        try withNewerFile.put(newer, as: "\(ids[0]).json")
        XCTAssertTrue(try empty.restore(contents).settingsApplied)
        XCTAssertEqual(empty.defaults.double(forKey: Prefs.fps), 60)
        for phone in [withFilter, withProfile, withDamagedFile, withNewerFile] {
            XCTAssertFalse(try phone.restore(contents).settingsApplied)
            XCTAssertEqual(phone.settings().count, 0)
        }
    }

    func testSettingsOnlyWithinTheirBounds() throws {
        func applied(_ settings: String, profiles: [Record] = []) throws -> NSDictionary {
            let manifest = #"{"created": "2026-01-01T12:00:00Z", "app": "0.1", "settings": \#(settings)}"#
            let phone = try makePhone()
            _ = try phone.restore(check(file([record("manifest.json", manifest), minimal[1]] + profiles)))
            return phone.settings() as NSDictionary
        }
        let long = String(repeating: "x", count: 64)
        XCTAssertEqual(try applied(#"{"fps": 1, "aperture": 0, "profile": "\#(long)", "drone": "dji-air-3"}"#),
                       ["fps": 1.0, "aperture": 0.0, "profile": long, "drone": "dji-air-3"])
        XCTAssertEqual(try applied(#"{"fps": 1000, "aperture": 64, "drone": "\#(ids[0])"}"#,
                                   profiles: [record("profiles/\(ids[0]).json", try profile(ids[0]))]),
                       ["fps": 1000.0, "aperture": 64.0, "drone": ids[0]])
        XCTAssertEqual(try applied(#"{"fps": 1001, "aperture": 0.4, "profile": "\#(long)x", "drone": "\#(ids[0])", "sunMode": true}"#),
                       ["sunMode": true])
        XCTAssertEqual(try applied(#"{"fps": 0.5, "aperture": 65, "drone": "\#(ids[0])", "isoThirdStops": false}"#,
                                   profiles: [record("profiles/\(ids[0]).json", newer)]),
                       ["isoThirdStops": false], "a profile that is not restored cannot be selected")
        XCTAssertEqual(try applied(#"{"fps": "60", "aperture": true, "profile": 1, "drone": [], "isoThirdStops": 1, "sunMode": "yes", "calibration": 2}"#), [:])
        XCTAssertEqual(try applied("[]"), [:])
    }

    // MARK: Failures

    func testFailureWhileWritingProfilesChangesNothing() throws {
        let phone = try makePhone()
        // The last entry fails after two files were written; the third id is already there.
        try phone.put(profile(ids[2]), as: "\(ids[2]).json")
        let before = try phone.files(), own = phone.store.own
        let files = try ids.map { ($0, try profile($0)) } + [("../x", newer)]
        XCTAssertThrowsError(try phone.store.addFiles(files)) {
            XCTAssertEqual($0 as? ProfileStoreError, .invalidID)
        }
        XCTAssertEqual(try phone.files(), before)
        XCTAssertEqual(phone.store.own, own)
    }

    func testReadOnlyProfileFolderChangesNothing() throws {
        let phone = try makePhone()
        try phone.put(profile(ids[0]), as: "\(ids[0]).json")
        phone.own(3)
        let contents = Backup.Contents(created: now, app: "0.1", settings: .init(fps: 60), filters: [.init(stops: 6, createdAt: 1)],
                                       profiles: [.init(id: ids[1], data: try profile(ids[1]), needsNewerApp: false)])
        let before = try phone.files()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: phone.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: phone.folder.path) }
        XCTAssertThrowsError(try phone.restore(contents))
        XCTAssertEqual(try phone.files(), before)
        XCTAssertEqual(try phone.filters().map(\.stops), [3], "the user's own unsaved filter is kept")
        XCTAssertEqual(phone.settings().count, 0)
    }

    func testFailureWhileSavingFiltersChangesNothing() throws {
        let contents = Backup.Contents(created: now, app: "0.1", settings: .init(fps: 60), filters: [.init(stops: 6, createdAt: 1)],
                                       profiles: try ids.prefix(2).map { .init(id: $0, data: try profile($0), needsNewerApp: false) })
        for hasData in [true, false] {
            let phone = try makePhone()
            if hasData {
                try phone.put(profile(ids[0]), as: "\(ids[0]).json")
                phone.own(3) // Toggled just before, not saved yet.
            }
            let before = try phone.files(), own = phone.store.own
            var filesDuringSave = 0
            XCTAssertThrowsError(try phone.restore(contents) { _ in
                filesDuringSave = try phone.files().count
                throw TestError()
            }) { XCTAssertTrue($0 is TestError) }
            XCTAssertEqual(filesDuringSave, 2, "the missing profiles had been written")
            XCTAssertEqual(try phone.files(), before)
            XCTAssertEqual(phone.store.own, own)
            try phone.context.save()
            XCTAssertEqual(try phone.filters().map(\.stops), hasData ? [3] : [])
            XCTAssertEqual(phone.settings().count, 0)
        }
    }

    // MARK: Profile store

    func testLoadingAgainRebuildsListAndCounts() throws {
        let phone = try makePhone()
        try phone.put(profile(ids[0]), as: "\(ids[0]).json")
        try phone.put(newer, as: "\(ids[1]).json")
        try phone.put(Data("{".utf8), as: "\(ids[2]).json")
        for _ in 1...2 {
            phone.store.load()
            XCTAssertEqual(phone.store.own.map(\.id), [ids[0]])
            XCTAssertEqual(phone.store.newerFileCount, 1)
            XCTAssertEqual(phone.store.damagedFileCount, 1)
        }
        try FileManager.default.removeItem(at: phone.folder)
        phone.store.load()
        XCTAssertEqual(phone.store.own, [])
        XCTAssertFalse(phone.store.hasFiles)
    }
}
