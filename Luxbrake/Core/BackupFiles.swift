import Foundation

/// Files around a backup: the temporary copy for the share sheet, the copies iOS puts
/// into Documents/Inbox, and reading a file the user picked or opened.
enum BackupFiles {
    static let fileExtension = "luxbrake"

    static let temporaryFolder = URL.temporaryDirectory.appending(path: "backup", directoryHint: .isDirectory)
    static let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)

    // MARK: Creating

    /// Writes a backup into the emptied temporary folder.
    static func create(filters: [Backup.Filter], profileFolder: URL, settings: Backup.Settings,
                       in folder: URL = temporaryFolder, now: Date = .now) throws -> (url: URL, contents: Backup.Contents) {
        removeTemporaryCopies(in: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name(for: now), directoryHint: .notDirectory)
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return (url, try Backup.write(filters: filters, profileFolder: profileFolder, settings: settings,
                                      app: app, to: url, now: now))
    }

    /// Short, with the difference in front: Files cuts long names in the middle.
    static func name(for date: Date, isGerman: Bool = Bundle.main.preferredLocalizations.first == "de") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = isGerman ? "dd.MM. HH-mm" : "MMM d HH-mm"
        return "\(formatter.string(from: date)) Luxbrake.\(fileExtension)"
    }

    /// At launch and before each backup.
    static func removeTemporaryCopies(in folder: URL = temporaryFolder) {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Opening

    /// Checks a file from outside the app. Coordinated, so that a file still in iCloud
    /// Drive is loaded first. This can take a while; `coordinator.cancel()` stops it.
    static func check(_ url: URL, coordinator: NSFileCoordinator = NSFileCoordinator()) throws -> Backup.Contents {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        var problem: NSError?
        var result: Result<Backup.Contents, Error>?
        coordinator.coordinate(readingItemAt: url, error: &problem) { url in
            result = Result { try Backup.check(url) }
        }
        if let result { return try result.get() }
        throw problem ?? CocoaError(.fileReadUnknown)
    }

    /// iOS puts a copy into the inbox when the other app hands over no original. Other
    /// files are the user's own and stay.
    static func removeInboxCopy(_ url: URL, inbox: URL = inbox) {
        guard url.deletingLastPathComponent().resolvingSymlinksInPath().path == inbox.resolvingSymlinksInPath().path else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Copies left behind, at launch. A new one may be the file the app was just opened with.
    static func removeOldInboxCopies(olderThan age: TimeInterval = 3600, inbox: URL = inbox, now: Date = .now) {
        let files = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.addedToDirectoryDateKey])) ?? []
        for url in files where url.pathExtension.lowercased() == fileExtension {
            let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
            guard let date = values?.addedToDirectoryDate ?? values?.creationDate else { continue }
            if now.timeIntervalSince(date) >= age { try? FileManager.default.removeItem(at: url) }
        }
    }
}
