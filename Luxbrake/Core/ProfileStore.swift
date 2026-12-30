import Foundation
import Observation
import os

enum ProfileStoreError: Error, Equatable {
    /// Own profiles are stored under a canonical UUID only.
    case invalidID
    /// A file this app could not read has that name; it is never overwritten.
    case unreadableFileExists
}

/// The user's own drone profiles, one v1 JSON file each. The folder is part of
/// the device backup and is not shared with other apps.
@MainActor @Observable
final class ProfileStore {
    /// Own profiles, sorted by name.
    private(set) var own: [DroneProfile] = []
    /// Files that need a newer app. Skipped and kept on disk.
    private(set) var newerFileCount = 0
    /// Files that are damaged or have a wrong id or name. Skipped and kept on disk.
    private(set) var damagedFileCount = 0

    /// `Backup` copies the files from here byte for byte.
    @ObservationIgnored let directory: URL
    @ObservationIgnored private let defaults: UserDefaults
    /// Counts only: never log profile contents, names or decoder messages.
    @ObservationIgnored private let log = Logger(subsystem: "de.nightshiftvibes.luxbrake", category: "profiles")

    /// - Parameter defaults: holds the stored drone id (`Prefs.drone`).
    init(directory: URL = .applicationSupportDirectory.appending(path: "Profiles", directoryHint: .isDirectory),
         defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
        load()
    }

    // MARK: Lookup

    /// The profile for a stored id. Views read it in `body`, so saving the
    /// selected profile updates them at once.
    func selected(id stored: String) -> DroneProfile {
        DroneProfile.selected(id: stored, own: own)
    }

    // MARK: Changes

    /// A new own profile, not stored until `save`. A copy of a copy keeps
    /// pointing at the built-in original.
    func copy(of profile: DroneProfile, name: String) -> DroneProfile {
        var copy = profile
        copy.id = UUID().uuidString
        copy.name = name
        copy.basedOn = profile.isOwn ? profile.basedOn : profile.id
        return copy
    }

    /// "DJI Air 3 (copy)", or "(copy 2)", "(copy 3)" … if that name is taken: the lowest
    /// number no profile has. A copy of a copy counts on instead of adding a second suffix.
    /// A long name is shortened so that the result is valid.
    /// - Parameter bundle: only tests pass another one, to choose the language.
    func copyName(for name: String, bundle: Bundle = .main) -> String {
        func suffixed(_ base: String, _ number: Int) -> String {
            // The number as text, so that it gets no grouping separator.
            number == 1 ? String(localized: "\(base) (copy)", bundle: bundle)
                : String(localized: "\(base) (copy \(String(number)))", bundle: bundle)
        }
        let base = Self.withoutCopySuffix(name, plain: suffixed("", 1), numbered: suffixed("", 2))
        let taken = Set((DroneProfile.builtIn + own).map(\.name))
        var number = 1
        while true {
            var candidate = suffixed(base, number)
            let excess = candidate.count - DroneProfile.nameLength.upperBound
            if excess > 0 {
                candidate = suffixed(base.dropLast(excess).trimmingCharacters(in: .whitespacesAndNewlines), number)
            }
            if !taken.contains(candidate) { return candidate }
            number += 1
        }
    }

    /// - Parameters:
    ///   - plain: the suffix without a number, " (copy)".
    ///   - numbered: the suffix with the number 2, " (copy 2)".
    private static func withoutCopySuffix(_ name: String, plain: String, numbered: String) -> String {
        let parts = numbered.components(separatedBy: "2")
        var base = name
        // More than one, because earlier versions wrote "(copy) (copy)".
        while true {
            var rest = base
            if rest.hasSuffix(plain) {
                rest.removeLast(plain.count)
            } else if parts.count == 2, rest.hasSuffix(parts[1]) {
                rest.removeLast(parts[1].count)
                let digits = rest.reversed().prefix { $0.isASCII && $0.isNumber }.count
                rest.removeLast(digits)
                guard digits > 0, rest.hasSuffix(parts[0]) else { return base }
                rest.removeLast(parts[0].count)
            } else {
                return base
            }
            rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.isEmpty { return base }
            base = rest
        }
    }

    /// Validates, then writes. If it throws, the old file, the list and the
    /// selected drone are unchanged.
    /// - Parameter select: also makes it the selected drone, as for a new copy.
    func save(_ profile: DroneProfile, select: Bool = false) throws {
        guard Self.isOwnID(profile.id) else { throw ProfileStoreError.invalidID }
        try profile.validate()
        let data = try profile.encoded()
        // Never write a file the loader would reject, e.g. another schema version.
        let stored = try DroneProfile.decode(from: data)

        let url = fileURL(id: profile.id)
        let index = own.firstIndex { $0.id == profile.id }
        if index == nil, FileManager.default.fileExists(atPath: url.path) {
            throw ProfileStoreError.unreadableFileExists
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)

        var profiles = own
        if let index { profiles[index] = stored } else { profiles.append(stored) }
        own = Self.sorted(profiles)
        if select { defaults.set(profile.id, forKey: Prefs.drone) }
    }

    /// Deletes an own profile. If it was selected, its built-in original is
    /// selected instead, or the default drone. Other ids are ignored.
    func delete(id: String) throws {
        guard let profile = own.first(where: { $0.id == id }) else { return }
        do {
            try FileManager.default.removeItem(at: fileURL(id: id))
        } catch CocoaError.fileNoSuchFile {
            // Already gone.
        }
        if defaults.string(forKey: Prefs.drone) == id {
            let original = profile.basedOn.flatMap { DroneProfile.builtInIDs.contains($0) ? $0 : nil }
            defaults.set(original ?? DroneProfile.defaultID, forKey: Prefs.drone)
        }
        own.removeAll { $0.id == id }
    }

    // MARK: Files

    /// Whether an id is a UUID in its canonical uppercase form. Only such ids
    /// become file names, and none of them can equal a built-in id.
    nonisolated static func isOwnID(_ id: String) -> Bool {
        UUID(uuidString: id)?.uuidString == id
    }

    /// Only for ids that passed `isOwnID`.
    private func fileURL(id: String) -> URL {
        directory.appending(path: "\(id).json", directoryHint: .notDirectory)
    }

    /// Whether there is any profile file, readable or not (as of the last `load`).
    var hasFiles: Bool { !own.isEmpty || newerFileCount > 0 || damagedFileCount > 0 }

    /// Whether an id has a file now, readable or not.
    func hasFile(id: String) -> Bool {
        Self.isOwnID(id) && FileManager.default.fileExists(atPath: fileURL(id: id).path)
    }

    /// Whether the file of an id has exactly these bytes. Not if it cannot be read.
    func hasFile(id: String, with data: Data) -> Bool {
        Self.isOwnID(id) && (try? Data(contentsOf: fileURL(id: id))) == data
    }

    /// Only for `Backup.restore`: the caller has checked the contents.
    /// Writes the files as they are and returns the ids it added. An
    /// id that has a file, readable or not, is skipped. If it throws, none was added.
    func addFiles(_ files: [(id: String, data: Data)]) throws -> [String] {
        var added: [String] = []
        do {
            for file in files {
                guard Self.isOwnID(file.id) else { throw ProfileStoreError.invalidID }
                if hasFile(id: file.id) { continue }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try file.data.write(to: fileURL(id: file.id), options: .atomic)
                added.append(file.id)
            }
        } catch {
            removeFiles(ids: added)
            throw error
        }
        load()
        return added
    }

    /// Only for `Backup.restore`. Takes back what `addFiles` added.
    func removeFiles(ids: [String]) {
        for id in ids where Self.isOwnID(id) { try? FileManager.default.removeItem(at: fileURL(id: id)) }
        load()
    }

    /// Rebuilds the list and the counts from the files.
    func load() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        var loaded: [DroneProfile] = []
        var newer = 0, damaged = 0
        for url in files where url.pathExtension.lowercased() == "json" {
            do {
                let profile = try DroneProfile.decode(from: Data(contentsOf: url))
                if Self.isOwnID(profile.id), url.lastPathComponent == "\(profile.id).json" {
                    loaded.append(profile)
                } else {
                    damaged += 1
                }
            } catch DroneProfileError.newerSchemaVersion {
                newer += 1
            } catch {
                damaged += 1
            }
        }
        own = Self.sorted(loaded)
        newerFileCount = newer
        damagedFileCount = damaged
        log.info("Own profiles: \(self.own.count) read, \(self.newerFileCount) newer, \(self.damagedFileCount) damaged")
    }

    private static func sorted(_ profiles: [DroneProfile]) -> [DroneProfile] {
        profiles.sorted {
            switch $0.name.localizedStandardCompare($1.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.id < $1.id
            }
        }
    }
}

// MARK: - Hint

extension DroneProfile {
    /// The settings hint for an own profile; nil for a built-in one.
    var ownProfileHint: String? {
        guard isOwn else { return nil }
        guard let original = Self.builtIn.first(where: { $0.id == basedOn }) else {
            return String(localized: "Own profile. Compare the values with your flight app.")
        }
        return String(localized: "Own profile, based on \(original.name). Compare the values with your flight app.")
    }
}
