import SwiftData
import SwiftUI

/// One restore from the opened file to the result. Opening changes nothing; only
/// `restore` does, after the user's yes.
@MainActor @Observable
final class BackupRestorer {
    enum State {
        case checking
        /// - Parameter plan: what a restore would do now.
        case question(Backup.Contents, plan: Backup.Plan)
        case done(Backup.Outcome)
        case failed(String)
    }

    /// nil while no file is open.
    private(set) var state: State?
    private(set) var fileName = ""

    /// Only when there is something to add; otherwise the question is just a message.
    var offersRestore: Bool {
        guard case .question(_, let plan) = state else { return false }
        return plan.outcome.question == .restore
    }

    /// Counts the opened files. A second file takes the place of the first, whose late
    /// answers are then ignored.
    @ObservationIgnored private var current = 0
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var coordinator: NSFileCoordinator?
    @ObservationIgnored private var window: BackupWindow?
    @ObservationIgnored private let showsWindow: Bool
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let check: Check

    typealias Check = @Sendable (URL, NSFileCoordinator) throws -> Backup.Contents

    /// - Parameter check: reads the file in the background; tests replace it to delay the answer.
    init(showsWindow: Bool = true, defaults: UserDefaults = .standard,
         check: @escaping Check = { try BackupFiles.check($0, coordinator: $1) }) {
        self.check = check
        self.showsWindow = showsWindow
        self.defaults = defaults
    }

    /// Checks the file in the background and then asks.
    @discardableResult
    func open(_ url: URL, profiles: ProfileStore, context: ModelContext) -> Task<Void, Never> {
        if let old = self.url, old != url { BackupFiles.removeInboxCopy(old) }
        coordinator?.cancel()
        current += 1
        let number = current
        self.url = url
        fileName = url.deletingPathExtension().lastPathComponent
        state = .checking
        if showsWindow {
            window?.close()
            window = BackupWindow(content: BackupRestoreSheet(restorer: self, profiles: profiles, context: context) { [weak self] in
                self?.close(number)
            }, onLost: { [weak self] in self?.close(number) })
        }
        // `cancel()` may be called from any thread.
        nonisolated(unsafe) let coordinator = NSFileCoordinator()
        self.coordinator = coordinator
        return Task { [check] in
            let result = await Task.detached { Result { try check(url, coordinator) } }.value
            guard number == current, state != nil else { return }
            do {
                let contents = try result.get()
                state = .question(contents, plan: try Backup.plan(contents, profiles: profiles, context: context))
            } catch {
                state = .failed(Backup.message(forReading: error))
            }
        }
    }

    func restore(profiles: ProfileStore, context: ModelContext) {
        guard case .question(let contents, _) = state else { return }
        do {
            state = .done(try Backup.restore(contents, profiles: profiles, context: context, defaults: defaults))
        } catch {
            state = .failed(String(localized: "The backup could not be restored. Nothing was changed. Is there enough free storage?"))
        }
    }

    func close() { close(current) }

    private func close(_ number: Int) {
        guard number == current else { return }
        coordinator?.cancel()
        coordinator = nil
        if let url { BackupFiles.removeInboxCopy(url) }
        url = nil
        state = nil
        window?.close()
        window = nil
    }
}

/// A window above the app's own. The question can so appear over any open sheet or
/// dialog, e.g. the profile editor with unsaved input, without touching it.
@MainActor
final class BackupWindow {
    /// Lets touches through to the app as long as no sheet is on screen.
    private final class PassThroughWindow: UIWindow {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            rootViewController?.presentedViewController == nil ? nil : super.hitTest(point, with: event)
        }
    }

    private let window: UIWindow?
    private var sceneObserver: (any NSObjectProtocol)?
    private var watch: Task<Void, Never>?

    /// - Parameters:
    ///   - patience: seconds outside the background for the sheet to appear; a cold start can be slow.
    ///   - onLost: called when the sheet did not appear or the scene went away.
    init(content: some View, patience: Int = 5, onLost: @escaping @MainActor () -> Void) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let scene else {
            window = nil
            watch = Task { onLost() }
            return
        }
        let app = scene.keyWindow ?? scene.windows.first
        app?.endEditing(true) // The keyboard would cover the question; the text stays.
        let window = PassThroughWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.accessibilityViewIsModal = true
        window.overrideUserInterfaceStyle = app?.overrideUserInterfaceStyle ?? .unspecified
        let controller = UIHostingController(rootView: content)
        controller.view.backgroundColor = .clear
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window

        sceneObserver = NotificationCenter.default.addObserver(
            forName: UIScene.didDisconnectNotification, object: scene, queue: .main) { _ in
            MainActor.assumeIsolated { onLost() }
        }
        watch = Task { [weak window] in
            var left = patience
            while left > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let controller = window?.rootViewController else { return }
                if controller.presentedViewController != nil { return }
                if scene.activationState != .background { left -= 1 }
            }
            onLost()
        }
    }

    func close() {
        watch?.cancel()
        if let sceneObserver { NotificationCenter.default.removeObserver(sceneObserver) }
        sceneObserver = nil
        guard let window, let scene = window.windowScene else { return }
        window.rootViewController?.dismiss(animated: false)
        window.isHidden = true
        window.windowScene = nil
        scene.windows.first { $0 !== window }?.makeKey()
    }
}

// MARK: - Texts

extension Backup {
    /// "2 will be added, 1 already there"; a part without entries is left out.
    /// - Parameter bundle: where the texts come from; tests pass one language.
    static func preview(added: Int, known: Int, bundle: Bundle = .main, locale: Locale = .current) -> String {
        var parts: [String] = []
        if added > 0 { parts.append(String(localized: "\(added) will be added", bundle: bundle, locale: locale)) }
        if known > 0 { parts.append(String(localized: "\(known) already there", bundle: bundle, locale: locale)) }
        return parts.isEmpty ? 0.formatted() : parts.joined(separator: ", ")
    }

    static func message(forCreating error: Error) -> String {
        switch error {
        case Failure.tooLarge: String(localized: "The backup would be too large. It was not created.")
        case Failure.notWritten: String(localized: "The backup did not pass the check after writing and was removed. Please try again.")
        // The Cocoa codes for writing files; the ones for reading are below.
        case let error as CocoaError where (512..<1024).contains(error.code.rawValue):
            String(localized: "The backup could not be created. Is there enough free storage?")
        default: String(localized: "The backup could not be created.")
        }
    }

    static func message(forReading error: Error) -> String {
        switch error as? Failure {
        case .notABackup: String(localized: "This file is not a Luxbrake backup.")
        case .newerVersion: String(localized: "This backup was made by a newer version of the app. Please update the app first.")
        case .tooLarge: String(localized: "The backup is too large. Nothing was changed.")
        case .damaged, .notWritten: String(localized: "The backup is damaged or incomplete. Nothing was changed.")
        case nil: String(localized: "The file could not be read. Nothing was changed.")
        }
    }
}
