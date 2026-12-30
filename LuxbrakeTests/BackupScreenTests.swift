import SwiftData
import SwiftUI
import XCTest
@testable import Luxbrake

/// Files around the backup, and the steps from opening a file to the result.
/// Folders, defaults and filters are the test's own.
@MainActor
final class BackupScreenTests: XCTestCase {
    private var root: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var container: ModelContainer!
    private var store: ProfileStore!
    private var context: ModelContext { container.mainContext }
    private let now = Date(timeIntervalSince1970: 1_767_268_800)

    override func setUp() async throws {
        suite = "BackupScreenTests-\(UUID().uuidString)"
        root = FileManager.default.temporaryDirectory.appending(path: suite, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        container = try ModelContainer(for: NDFilter.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        store = ProfileStore(directory: root.appending(path: "Profiles", directoryHint: .isDirectory), defaults: defaults)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try FileManager.default.removeItem(at: root)
    }

    /// A backup with one own profile, two filters and 60 fps.
    private func makeBackup(_ name: String = "test") throws -> URL {
        let source = ProfileStore(directory: root.appending(path: "source-\(name)"), defaults: defaults)
        try source.save(source.copy(of: .miniFivePro, name: "Mine"))
        let url = root.appending(path: "\(name).luxbrake")
        _ = try Backup.write(filters: [.init(stops: 3, createdAt: 0), .init(stops: 6, createdAt: 0)],
                             profileFolder: source.directory, settings: .init(fps: 60), app: "0.1", to: url)
        return url
    }

    private func makeRestorer() -> BackupRestorer { BackupRestorer(showsWindow: false, defaults: defaults) }

    private func filterCount() throws -> Int { try context.fetchCount(FetchDescriptor<NDFilter>()) }

    // MARK: Files

    func testBackupName() {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 22, minute: 5))!
        XCTAssertEqual(BackupFiles.name(for: date, isGerman: true), "03.12. 22-05 Luxbrake.luxbrake")
        XCTAssertEqual(BackupFiles.name(for: date, isGerman: false), "Dec 3 22-05 Luxbrake.luxbrake")
    }

    func testCreatingReplacesTheLastTemporaryCopy() throws {
        let folder = root.appending(path: "temporary", directoryHint: .isDirectory)
        func create(at date: Date) throws -> URL {
            try BackupFiles.create(filters: [], profileFolder: store.directory, settings: .init(), in: folder, now: date).url
        }
        _ = try create(at: now)
        _ = try create(at: now) // Twice in one minute: the same name.
        let url = try create(at: now.addingTimeInterval(120))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
        XCTAssertEqual(try BackupFiles.check(url).created, now.addingTimeInterval(120))
        BackupFiles.removeTemporaryCopies(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testOnlyInboxCopiesAreRemoved() throws {
        let inbox = root.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let copy = inbox.appending(path: "a.luxbrake"), own = root.appending(path: "a.luxbrake")
        for url in [copy, own] { try Data().write(to: url) }

        BackupFiles.removeOldInboxCopies(inbox: inbox)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "it may be the file just opened")
        for url in [copy, own] { BackupFiles.removeInboxCopy(url, inbox: inbox) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: own.path), "the user's own file")

        try Data().write(to: copy)
        let other = inbox.appending(path: "a.txt")
        try Data().write(to: other)
        let added = try XCTUnwrap(try copy.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate)
        BackupFiles.removeOldInboxCopies(inbox: inbox, now: added.addingTimeInterval(3599))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        BackupFiles.removeOldInboxCopies(inbox: inbox, now: added.addingTimeInterval(3600))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        BackupFiles.removeOldInboxCopies(inbox: inbox, now: added.addingTimeInterval(7200))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path), "only backups")
    }

    // MARK: From the file to the result

    func testOpeningAsksAndOnlyRestoringChanges() async throws {
        let restorer = makeRestorer(), url = try makeBackup()
        await restorer.open(url, profiles: store, context: context).value
        XCTAssertEqual(restorer.fileName, "test")
        guard case .question(let contents, let plan) = restorer.state else { return XCTFail("no question") }
        XCTAssertEqual(contents.filters.count, 2)
        XCTAssertEqual(plan.outcome, .init(profilesAdded: 1, filtersAdded: 2, settingsApplied: true))
        XCTAssertTrue(plan.isPhoneEmpty)
        XCTAssertEqual(store.own, [])
        XCTAssertEqual(try filterCount(), 0)
        XCTAssertNil(defaults.object(forKey: Prefs.fps))

        restorer.restore(profiles: store, context: context)
        guard case .done(let outcome) = restorer.state else { return XCTFail("no result") }
        XCTAssertEqual(outcome, plan.outcome)
        XCTAssertEqual(store.own.map(\.name), ["Mine"])
        XCTAssertEqual(try filterCount(), 2)
        XCTAssertEqual(defaults.double(forKey: Prefs.fps), 60)

        restorer.close()
        XCTAssertNil(restorer.state)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the user's file stays")
    }

    func testTheQuestionNamesTheSettingsOnlyWithoutOwnData() async throws {
        context.insert(NDFilter(stops: 3)) // Not saved yet.
        let restorer = makeRestorer()
        await restorer.open(try makeBackup(), profiles: store, context: context).value
        guard case .question(_, let plan) = restorer.state else { return XCTFail("no question") }
        XCTAssertEqual(plan.outcome, .init(profilesAdded: 1, filtersAdded: 1, filtersKnown: 1))
        XCTAssertFalse(plan.isPhoneEmpty)
    }

    func testRestoreIsOfferedOnlyWhenSomethingIsAdded() async throws {
        let restorer = makeRestorer(), url = try makeBackup(), empty = root.appending(path: "empty.luxbrake")
        _ = try Backup.write(filters: [], profileFolder: root.appending(path: "none"), settings: .init(), app: "0.1", to: empty)
        XCTAssertFalse(restorer.offersRestore, "no file")
        await restorer.open(url, profiles: store, context: context).value
        XCTAssertTrue(restorer.offersRestore)
        restorer.restore(profiles: store, context: context)
        XCTAssertFalse(restorer.offersRestore, "done")
        for (file, question) in [(url, Backup.Outcome.Question.allThere), (empty, .nothingToAdd)] {
            await restorer.open(file, profiles: store, context: context).value
            guard case .question(_, let plan) = restorer.state else { return XCTFail("no question") }
            XCTAssertEqual(plan.outcome.question, question)
            XCTAssertFalse(restorer.offersRestore, "\(question)")
        }
    }

    func testTheRowsSayWhatIsAddedAndWhatIsThere() throws {
        let rows = [(2, 1, "2 will be added, 1 already there", "2 kommen dazu, 1 schon vorhanden"),
                    (1, 0, "1 will be added", "1 kommt dazu"), (0, 3, "3 already there", "3 schon vorhanden"), (0, 0, "0", "0")]
        for language in ["en", "de"] {
            let bundle = try XCTUnwrap(Bundle(path: XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))))
            for (added, known, english, german) in rows {
                XCTAssertEqual(Backup.preview(added: added, known: known, bundle: bundle, locale: Locale(identifier: language)),
                               language == "de" ? german : english)
            }
        }
    }

    /// No promise when the only setting is a drone whose profile cannot be restored.
    func testTheQuestionNamesNoSettingsThatCannotBeTaken() throws {
        let own = "00000000-0000-4000-8000-00000000000A"
        func takes(_ settings: Backup.Settings, newer: Bool? = nil) throws -> Bool {
            let profiles = newer.map { [Backup.Profile(id: own, data: Data(), needsNewerApp: $0)] } ?? []
            return try Backup.plan(.init(created: now, app: "", settings: settings, filters: [], profiles: profiles),
                                   profiles: store, context: context).outcome.settingsApplied
        }
        XCTAssertFalse(try takes(.init()))
        XCTAssertTrue(try takes(.init(drone: "dji-air-3")))
        XCTAssertFalse(try takes(.init(drone: own)))
        XCTAssertFalse(try takes(.init(drone: own), newer: true))
        XCTAssertTrue(try takes(.init(drone: own), newer: false))
        XCTAssertTrue(try takes(.init(drone: own, fps: 60)))
    }

    /// Cancel also stops a file that is still being loaded, e.g. from iCloud Drive.
    func testClosingAndASecondFileStopTheReading() async throws {
        let url = try makeBackup()
        for closes in [true, false] {
            let release = DispatchSemaphore(value: 0), wasStopped = expectation(description: "stopped, closes: \(closes)")
            let restorer = BackupRestorer(showsWindow: false, defaults: defaults) { file, coordinator in
                guard file == url else { throw CocoaError(.fileReadUnknown) }
                release.wait()
                do {
                    return try BackupFiles.check(file, coordinator: coordinator)
                } catch CocoaError.userCancelled {
                    wasStopped.fulfill()
                    throw CocoaError(.userCancelled)
                }
            }
            let first = restorer.open(url, profiles: store, context: context)
            if closes {
                restorer.close()
            } else {
                await restorer.open(root.appending(path: "other"), profiles: store, context: context).value
            }
            release.signal()
            await first.value
            await fulfillment(of: [wasStopped], timeout: 5)
            if closes { XCTAssertNil(restorer.state) }
        }
    }

    func testAClosedFileDoesNotComeBack() async throws {
        let restorer = makeRestorer()
        let check = restorer.open(try makeBackup(), profiles: store, context: context)
        restorer.close()
        await check.value
        XCTAssertNil(restorer.state)
    }

    func testASecondFileTakesThePlaceOfTheFirst() async throws {
        let url = try makeBackup(), release = DispatchSemaphore(value: 0)
        let restorer = BackupRestorer(showsWindow: false, defaults: defaults) { file, _ in
            guard file == url else { throw Backup.Failure.notABackup }
            release.wait() // The first answer comes last.
            return try BackupFiles.check(file)
        }
        let first = restorer.open(url, profiles: store, context: context)
        await restorer.open(root.appending(path: "second.luxbrake"), profiles: store, context: context).value
        release.signal()
        await first.value
        XCTAssertEqual(restorer.fileName, "second")
        guard case .failed = restorer.state else { return XCTFail("the first file came back") }
    }

    func testBadFilesAreExplained() async throws {
        let good = try Data(contentsOf: makeBackup())
        var newer = good
        newer[Backup.magic.count + 3] = 2
        let files: [(String, Data?)] = [
            ("foreign", Data("some text".utf8)), ("damaged", good.dropLast()), ("newer", newer),
            ("large", good + Data(count: Backup.maxFileSize)), ("missing", nil),
        ]
        var messages = Set<String>()
        for (name, data) in files {
            let url = root.appending(path: "\(name).luxbrake"), restorer = makeRestorer()
            try data?.write(to: url)
            await restorer.open(url, profiles: store, context: context).value
            guard case .failed(let message) = restorer.state else { return XCTFail(name) }
            messages.insert(message)
        }
        XCTAssertEqual(messages.count, files.count, "one text each: \(messages)")
    }

    func testCreatingErrorsAreExplained() {
        let errors: [Error] = [Backup.Failure.tooLarge, Backup.Failure.notWritten, CocoaError(.fileWriteOutOfSpace), CocoaError(.fileReadNoPermission)]
        XCTAssertEqual(Set(errors.map(Backup.message(forCreating:))).count, errors.count, "one text each")
        XCTAssertEqual(Backup.message(forCreating: CocoaError(.fileWriteUnknown)), Backup.message(forCreating: CocoaError(.fileWriteOutOfSpace)))
    }

    func testAFailedRestoreIsExplained() async throws {
        let restorer = makeRestorer()
        await restorer.open(try makeBackup(), profiles: store, context: context).value
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path) // No "Profiles" folder can be made.
        restorer.restore(profiles: store, context: context)
        guard case .failed = restorer.state else { return XCTFail("not failed") }
        XCTAssertEqual(try filterCount(), 0)
    }

    func testAnImplausibleDateIsNotShown() {
        func contents(_ seconds: Double) -> Backup.Contents {
            .init(created: Date(timeIntervalSince1970: seconds), app: "", settings: .init(), filters: [], profiles: [])
        }
        // 2000-01-01 and 2100-01-01, 00:00 UTC.
        for seconds in [946_684_800, 1_767_268_800, 4_102_444_800.0] { XCTAssertTrue(contents(seconds).isDatePlausible) }
        for seconds in [0, 946_684_799, 4_102_444_801.0] { XCTAssertFalse(contents(seconds).isDatePlausible) }
    }

    // MARK: Window

    /// Without a visible question the window neither catches touches nor stays.
    func testAWindowWithoutASheetIsLost() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let before = scene.windows, isLost = expectation(description: "lost")
        let overlay = BackupWindow(content: Color.red, patience: 1) { isLost.fulfill() }
        let window = try XCTUnwrap(scene.windows.first { !before.contains($0) })
        try await Task.sleep(for: .milliseconds(200)) // Laid out, so that it could be hit.
        XCTAssertNil(window.hitTest(CGPoint(x: window.bounds.midX, y: window.bounds.midY), with: nil))
        await fulfillment(of: [isLost], timeout: 10)
        overlay.close()
        XCTAssertEqual(scene.windows, before)
    }

    func testAClosedSceneEndsTheQuestion() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let isLost = expectation(description: "lost")
        let overlay = BackupWindow(content: Color.red, patience: 60) { isLost.fulfill() }
        NotificationCenter.default.post(name: UIScene.didDisconnectNotification, object: scene)
        await fulfillment(of: [isLost], timeout: 5)
        overlay.close()
    }

    /// The editor with unsaved input stays as it is below the question.
    func testTheQuestionLeavesAnOpenSheetAlone() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let main = try XCTUnwrap(scene.windows.first), base = try XCTUnwrap(main.rootViewController)
        let sheet = UIViewController()
        base.present(sheet, animated: false)
        let before = scene.windows

        let restorer = BackupRestorer(defaults: defaults)
        await restorer.open(try makeBackup(), profiles: store, context: context).value
        let added = scene.windows.filter { !before.contains($0) }
        XCTAssertEqual(added.count, 1)
        let window = try XCTUnwrap(added.first)
        XCTAssertTrue(window.windowLevel > main.windowLevel && window.isKeyWindow && window.accessibilityViewIsModal)
        let center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        func wait(until isDone: () -> Bool) async throws {
            for _ in 0..<50 where !isDone() { try await Task.sleep(for: .milliseconds(100)) }
        }
        let controller = try XCTUnwrap(window.rootViewController)
        try await wait { controller.presentedViewController?.isBeingPresented == false }
        XCTAssertNotNil(controller.presentedViewController)
        XCTAssertNotNil(window.hitTest(center, with: nil))
        XCTAssertTrue(base.presentedViewController === sheet)

        restorer.close()
        XCTAssertEqual(scene.windows, before)
        XCTAssertTrue(base.presentedViewController === sheet)
        XCTAssertTrue(main.isKeyWindow)
        sheet.dismiss(animated: false)
    }

    // MARK: File type

    func testTheAppDeclaresTheFileType() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let types = try XCTUnwrap(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        XCTAssertEqual(types.count, 1)
        XCTAssertEqual(types[0]["UTTypeIdentifier"] as? String, "de.nightshiftvibes.luxbrake.backup")
        XCTAssertEqual(types[0]["UTTypeTagSpecification"] as? [String: [String]], ["public.filename-extension": [BackupFiles.fileExtension]])
        let documents = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]])
        XCTAssertEqual(documents.map { $0["LSItemContentTypes"] as? [String] }, [["de.nightshiftvibes.luxbrake.backup"]])
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)
        XCTAssertNil(info["UIFileSharingEnabled"], "the app folder stays private")
        for name in try XCTUnwrap(types[0]["UTTypeIconFiles"] as? [String]) {
            XCTAssertNotNil(UIImage(named: name), name)
        }
        XCTAssertNotNil(info["NSCameraUsageDescription"], "the generated part is still there")
    }
}
