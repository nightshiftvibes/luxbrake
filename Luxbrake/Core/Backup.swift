import CryptoKit
import Foundation
import SwiftData

/// One file with the user's own profiles, filters and settings, to keep somewhere
/// safe or to move to another phone.
///
/// Version 1, frozen, all numbers big endian: `magic`, version (UInt32), records,
/// SHA-256 of everything before it. A record is the length of its name (UInt16),
/// the length of its data (UInt32), the name (UTF-8) and the data.
/// The records are `manifest.json` and `filters.json`, exactly once each, and one
/// `profiles/<UUID>.json` per own profile, byte for byte as on disk. Order does not
/// matter, and records with an unknown name are skipped.
///
/// Damage to the structure (checksum, length, a name used twice, a record missing) refuses
/// the whole file. A single bad profile or filter is only left out and counted, so that
/// one bad entry does not cost the user the rest.
///
/// Writing and checking need no main actor; only `restore` changes the app's data.
enum Backup {
    static let magic = Data("LUXBRAKE-BACKUP\n".utf8)
    static let version: UInt32 = 1

    static let maxFileSize = 4 * 1024 * 1024
    static let maxProfileSize = 64 * 1024
    static let maxProfiles = 200
    static let maxFilters = 1000
    static let maxBrandLength = 1000
    /// One character can take any number of bytes.
    static let maxBrandBytes = 4000

    /// 2000 to 2100.
    static let plausibleDates = Date(timeIntervalSince1970: 946_684_800)...Date(timeIntervalSince1970: 4_102_444_800)

    private static let headerSize = magic.count + 4
    private static let checksumSize = 32
    private static let manifestName = "manifest.json"
    private static let filtersName = "filters.json"
    private static let profilePrefix = "profiles/"

    enum Failure: Error, Equatable {
        /// A file of another kind.
        case notABackup
        /// Made by a newer version of the app: update first.
        case newerVersion
        case tooLarge
        case damaged
        /// The written file did not read back as intended; it was removed.
        case notWritten
    }

    // MARK: Contents

    struct Contents: Equatable, Sendable {
        /// Whole seconds.
        var created: Date
        /// The app version that wrote the file.
        var app: String
        var settings: Settings
        var filters: [Filter]
        var profiles: [Profile]
        /// Damaged entries and entries outside the limits.
        var filtersLeftOut = 0
        var profilesLeftOut = 0
    }

    struct Profile: Equatable, Sendable {
        /// A canonical UUID.
        var id: String
        /// The file byte for byte, so that unknown fields survive.
        var data: Data
        /// Has a newer schema version: this app keeps it in a backup but cannot restore it.
        var needsNewerApp: Bool
    }

    struct Filter: Equatable, Sendable {
        var stops: Int
        var brand = ""
        var isPolarizer = false
        /// `timeIntervalSinceReferenceDate`; information only.
        var createdAt: Double

        /// The entries within the limits, at most `maxFilters`.
        fileprivate static func withinLimits(_ filters: [Filter]) -> [Filter] {
            Array(filters.filter(\.isWithinLimits).prefix(maxFilters))
        }

        private var isWithinLimits: Bool {
            (1...30).contains(stops) && brand.count <= maxBrandLength && brand.utf8.count <= maxBrandBytes
        }

        /// An implausible date (outside 2000 to 2100) becomes `now`.
        fileprivate func withPlausibleDate(now: Date) -> Filter {
            var filter = self
            if !plausibleDates.contains(Date(timeIntervalSinceReferenceDate: createdAt)) {
                filter.createdAt = now.timeIntervalSinceReferenceDate
            }
            return filter
        }
    }

    /// Never in here: the calibration, which belongs to the phone, and the last inputs
    /// of the Meter tab.
    struct Settings: Equatable, Sendable {
        var drone: String?
        var fps: Double?
        var profile: String?
        var aperture: Double?
        var isoThirdStops: Bool?
        var sunMode: Bool?

        /// Without values outside their bounds. `drone` is checked when restoring.
        fileprivate var plausible: Settings {
            var settings = self
            if let fps, !DroneProfile.fpsRange.contains(fps) { settings.fps = nil }
            if let aperture, aperture != 0, !DroneProfile.apertureRange.contains(aperture) { settings.aperture = nil }
            if let profile, profile.count > 64 { settings.profile = nil }
            return settings
        }
    }

    // MARK: Writing

    /// Writes a backup, reads it back and compares. A file already at `url` is never
    /// touched: it is an error. After any other failure there is no file at `url`.
    /// - Parameter store: writes the bytes; tests replace it to damage the file.
    /// - Returns: what the file holds, and how much was left out.
    static func write(filters: [Filter], profileFolder: URL, settings: Settings, app: String,
                      to url: URL, now: Date = .now,
                      store: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) throws -> Contents {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let kept = Filter.withinLimits(filters).map { $0.withPlausibleDate(now: now) }
        var contents = Contents(created: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)),
                                app: app, settings: settings.plausible, filters: kept, profiles: [],
                                filtersLeftOut: filters.count - kept.count)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        var file = magic + bytes(version)
        file += record(manifestName, try encoder.encode(
            Manifest(created: contents.created, app: app, settings: contents.settings)))
        file += record(filtersName, try encoder.encode(contents.filters))
        guard file.count + checksumSize <= maxFileSize else { throw Failure.tooLarge }

        for url in try profileFiles(in: profileFolder) {
            let id = url.deletingPathExtension().lastPathComponent
            guard url.lastPathComponent == "\(id).json", ProfileStore.isOwnID(id),
                  contents.profiles.count < maxProfiles,
                  let data = try? Data(contentsOf: url), let profile = Self.profile(id: id, data: data) else {
                contents.profilesLeftOut += 1
                continue
            }
            let entry = record("\(profilePrefix)\(id).json", data)
            guard file.count + entry.count + checksumSize <= maxFileSize else {
                contents.profilesLeftOut += 1
                continue
            }
            file += entry
            contents.profiles.append(profile)
        }
        file += Data(SHA256.hash(data: file))

        var expected = contents
        expected.filtersLeftOut = 0
        expected.profilesLeftOut = 0
        do {
            try store(file, url)
            guard try check(url, now: now) == expected else { throw Failure.notWritten }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error is Failure ? Failure.notWritten : error
        }
        return contents
    }

    /// The profile files, sorted by name. A folder that exists but cannot be read stops
    /// the backup; a phone without own profiles has no folder.
    private static func profileFiles(in folder: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func record(_ name: String, _ data: Data) -> Data {
        bytes(UInt16(name.utf8.count)) + bytes(UInt32(data.count)) + Data(name.utf8) + data
    }

    private static func bytes(_ number: some FixedWidthInteger) -> Data {
        withUnsafeBytes(of: number.bigEndian) { Data($0) }
    }

    // MARK: Checking

    /// Checks a whole file and returns what can be restored from it. Changes nothing.
    /// Throws `Failure` for a bad file, other errors if it cannot be read.
    static func check(_ url: URL, now: Date = .now) throws -> Contents {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // Kind and version come first: neither the size limit nor the checksum of
        // version 1 says anything about other files.
        let header = try handle.read(upToCount: headerSize) ?? Data()
        guard header.starts(with: magic) else { throw Failure.notABackup }
        guard header.count == headerSize else { throw Failure.damaged }
        let fileVersion = number(header.dropFirst(magic.count))
        guard fileVersion > 0 else { throw Failure.damaged }
        guard fileVersion <= Int(version) else { throw Failure.newerVersion }
        guard try handle.seekToEnd() <= UInt64(maxFileSize) else { throw Failure.tooLarge }
        try handle.seek(toOffset: 0)
        let file = try handle.read(upToCount: maxFileSize) ?? Data()

        guard file.count >= headerSize + checksumSize,
              Data(SHA256.hash(data: file.dropLast(checksumSize))) == file.suffix(checksumSize) else {
            throw Failure.damaged
        }
        return try contents(of: records(in: file.dropFirst(headerSize).dropLast(checksumSize)), now: now)
    }

    private static func records(in body: Data) throws -> [(name: String, data: Data)] {
        var rest = body
        func take(_ count: Int) throws -> Data {
            guard count > 0, count <= rest.count else { throw Failure.damaged }
            defer { rest = rest.dropFirst(count) }
            return rest.prefix(count)
        }
        var names = Set<Data>()
        var records: [(name: String, data: Data)] = []
        while !rest.isEmpty {
            let nameLength = number(try take(2)), dataLength = number(try take(4))
            let title = Data(try take(nameLength)), data = Data(try take(dataLength))
            guard names.insert(title).inserted, let name = String(validating: title, as: UTF8.self) else {
                throw Failure.damaged
            }
            records.append((name, data))
        }
        return records
    }

    private static func contents(of records: [(name: String, data: Data)], now: Date) throws -> Contents {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var manifest: Manifest?
        var filters: [Lenient<Filter>]?
        var profiles: [Profile] = []
        var profilesLeftOut = 0
        for (name, data) in records {
            if name == manifestName {
                manifest = try? decoder.decode(Manifest.self, from: data)
            } else if name == filtersName {
                filters = try? decoder.decode([Lenient<Filter>].self, from: data)
            } else if name.utf8.starts(with: profilePrefix.utf8) {
                let id = String(name.dropFirst(profilePrefix.count).dropLast(".json".count))
                guard ProfileStore.isOwnID(id), name == "\(profilePrefix)\(id).json" else { throw Failure.damaged }
                if profiles.count < maxProfiles, let profile = Self.profile(id: id, data: data) {
                    profiles.append(profile)
                } else {
                    profilesLeftOut += 1
                }
            }
        }
        guard let manifest, let filters else { throw Failure.damaged }
        let kept = Filter.withinLimits(filters.compactMap(\.value)).map { $0.withPlausibleDate(now: now) }
        return Contents(created: manifest.created, app: manifest.app, settings: manifest.settings.plausible,
                        filters: kept, profiles: profiles,
                        filtersLeftOut: filters.count - kept.count, profilesLeftOut: profilesLeftOut)
    }

    /// nil for a profile that is too large, damaged or has another id. The id of a
    /// newer profile is not compared: its shape is unknown.
    private static func profile(id: String, data: Data) -> Profile? {
        guard data.count <= maxProfileSize else { return nil }
        do {
            guard try DroneProfile.decode(from: data).id == id else { return nil }
            return Profile(id: id, data: data, needsNewerApp: false)
        } catch DroneProfileError.newerSchemaVersion {
            return Profile(id: id, data: data, needsNewerApp: true)
        } catch {
            return nil
        }
    }

    private static func number(_ data: Data) -> Int { data.reduce(0) { $0 << 8 | Int($1) } }

    // MARK: Restoring

    struct Outcome: Equatable {
        var profilesAdded = 0
        var profilesKnown = 0
        /// Known ones whose file on the phone is not the one in the backup, e.g. edited since or damaged.
        var profilesDiffering = 0
        var profilesLeftOut = 0
        var profilesNewer = 0
        var filtersAdded = 0
        var filtersKnown = 0
        var filtersLeftOut = 0
        /// Settings are taken over only on a phone without filters and profile files.
        var settingsApplied = false

        /// What the user is asked or told before anything happens.
        enum Question { case restore, allThere, nothingToAdd }

        var question: Question {
            if profilesAdded + filtersAdded > 0 || settingsApplied { return .restore }
            let known = profilesKnown + filtersKnown
            let notThere = profilesDiffering + profilesLeftOut + profilesNewer + filtersLeftOut
            return known > 0 && notThere == 0 ? .allThere : .nothingToAdd
        }
    }

    /// What restoring would do now. The question shows its outcome, and `restore` carries it out,
    /// so there is only one comparison.
    struct Plan {
        fileprivate var profiles: [Profile] = []
        fileprivate var filters: [Filter] = []
        fileprivate var settings = Settings()
        fileprivate(set) var outcome = Outcome()
        /// Neither filters nor profile files.
        fileprivate(set) var isPhoneEmpty = false
    }

    /// Compares the contents with the phone, also with changes that are not saved yet. Changes nothing.
    @MainActor
    static func plan(_ contents: Contents, profiles store: ProfileStore, context: ModelContext) throws -> Plan {
        store.load()
        let existing = try context.fetch(FetchDescriptor<NDFilter>())

        // `check` did this already; the limits hold for any other caller too.
        let filters = Filter.withinLimits(contents.filters)
        let restorable = contents.profiles.filter { !$0.needsNewerApp }
        var plan = Plan()
        plan.outcome.profilesLeftOut = contents.profilesLeftOut
        plan.outcome.profilesNewer = contents.profiles.count - restorable.count
        plan.outcome.filtersLeftOut = contents.filtersLeftOut + contents.filters.count - filters.count

        var ids = Set<String>() // `check` allows every id once, another caller may not.
        plan.profiles = restorable.filter { !store.hasFile(id: $0.id) && ids.insert($0.id).inserted }
        plan.outcome.profilesAdded = plan.profiles.count
        plan.outcome.profilesKnown = restorable.count - plan.profiles.count
        plan.outcome.profilesDiffering = restorable.count { store.hasFile(id: $0.id) && !store.hasFile(id: $0.id, with: $0.data) }

        var owned = existing.reduce(into: [FilterKey: Int]()) { $0[FilterKey(Filter($1)), default: 0] += 1 }
        for filter in filters {
            let key = FilterKey(filter)
            if let count = owned[key], count > 0 {
                owned[key] = count - 1
                plan.outcome.filtersKnown += 1
            } else {
                plan.filters.append(filter)
                plan.outcome.filtersAdded += 1
            }
        }

        plan.isPhoneEmpty = existing.isEmpty && !store.hasFiles
        if plan.isPhoneEmpty {
            plan.settings = contents.settings.plausible.withKnownDrone(ownIDs: restorable.map(\.id))
            plan.outcome.settingsApplied = plan.settings != Settings()
        }
        return plan
    }

    /// Adds what is missing; nothing on the phone is replaced. If it throws, profiles,
    /// filters and settings are as before.
    /// - Parameter save: saves the added filters; tests replace it to make that fail.
    @MainActor
    static func restore(_ contents: Contents, profiles store: ProfileStore, context: ModelContext,
                        defaults: UserDefaults = .standard,
                        save: (ModelContext) throws -> Void = { try $0.save() }) throws -> Outcome {
        // The user's own unsaved changes must not go with a rollback below.
        try context.save()
        let plan = try Self.plan(contents, profiles: store, context: context)
        let addedIDs = try store.addFiles(plan.profiles.map { ($0.id, $0.data) })
        do {
            for filter in plan.filters { context.insert(NDFilter(filter)) }
            try save(context)
        } catch {
            context.rollback()
            store.removeFiles(ids: addedIDs)
            throw error
        }
        plan.settings.apply(to: defaults)
        return plan.outcome
    }

    /// Filters are matched by count per key; the date plays no part.
    private struct FilterKey: Hashable {
        var stops: Int
        var brand: String
        var isPolarizer: Bool

        init(_ filter: Filter) {
            stops = filter.stops
            brand = filter.brand
            isPolarizer = filter.isPolarizer
        }
    }
}

// MARK: - App data

extension Backup.Filter {
    init(_ filter: NDFilter) {
        self.init(stops: filter.stops, brand: filter.brand, isPolarizer: filter.isPolarizer,
                  createdAt: filter.createdAt.timeIntervalSinceReferenceDate)
    }
}

private extension NDFilter {
    convenience init(_ filter: Backup.Filter) {
        self.init(stops: filter.stops, brand: filter.brand, isPolarizer: filter.isPolarizer)
        createdAt = Date(timeIntervalSinceReferenceDate: filter.createdAt)
    }
}

extension Backup.Settings {
    init(from defaults: UserDefaults) {
        self.init(drone: defaults.string(forKey: Prefs.drone),
                  fps: defaults.object(forKey: Prefs.fps) as? Double,
                  profile: defaults.string(forKey: Prefs.profile),
                  aperture: defaults.object(forKey: Prefs.aperture) as? Double,
                  isoThirdStops: defaults.object(forKey: Prefs.isoThirdStops) as? Bool,
                  sunMode: defaults.object(forKey: Prefs.sunMode) as? Bool)
    }

    /// Without a drone that is neither built in nor one of these own profiles.
    fileprivate func withKnownDrone(ownIDs: [String]) -> Self {
        var known = self
        if let drone, !(DroneProfile.builtInIDs + ownIDs).contains(drone) { known.drone = nil }
        return known
    }

    fileprivate func apply(to defaults: UserDefaults) {
        let values: [(String, Any?)] = [
            (Prefs.drone, drone), (Prefs.fps, fps), (Prefs.profile, profile),
            (Prefs.aperture, aperture), (Prefs.isoThirdStops, isoThirdStops), (Prefs.sunMode, sunMode),
        ]
        for case let (key, value?) in values { defaults.set(value, forKey: key) }
    }
}

// MARK: - JSON

private struct Manifest: Codable {
    var created: Date
    var app: String
    var settings: Backup.Settings

    init(created: Date, app: String, settings: Backup.Settings) {
        self.created = created
        self.app = app
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        created = try values.decode(Date.self, forKey: .created)
        app = try values.decode(String.self, forKey: .app)
        settings = (try? values.decode(Backup.Settings.self, forKey: .settings)) ?? Backup.Settings()
    }
}

/// Decodes to nil instead of failing the whole list.
private struct Lenient<Value: Decodable>: Decodable {
    var value: Value?

    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

extension Backup.Filter: Codable {
    private enum CodingKeys: String, CodingKey { case stops, brand, isPolarizer, createdAt }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        stops = try values.decode(Int.self, forKey: .stops)
        brand = try values.decodeIfPresent(String.self, forKey: .brand) ?? ""
        isPolarizer = try values.decodeIfPresent(Bool.self, forKey: .isPolarizer) ?? false
        // A missing date is as good as an implausible one.
        createdAt = try values.decodeIfPresent(Double.self, forKey: .createdAt) ?? -.infinity
    }
}

/// The keys are part of the format. A value of the wrong type is left out.
extension Backup.Settings: Codable {
    private enum CodingKeys: String, CodingKey { case drone, fps, profile, aperture, isoThirdStops, sunMode }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        drone = try? values.decode(String.self, forKey: .drone)
        fps = try? values.decode(Double.self, forKey: .fps)
        profile = try? values.decode(String.self, forKey: .profile)
        aperture = try? values.decode(Double.self, forKey: .aperture)
        isoThirdStops = try? values.decode(Bool.self, forKey: .isoThirdStops)
        sunMode = try? values.decode(Bool.self, forKey: .sunMode)
    }
}
