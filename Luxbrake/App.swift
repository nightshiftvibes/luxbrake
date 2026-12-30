import SwiftData
import SwiftUI

@main
struct LuxbrakeApp: App {
    /// Reads the own profiles before the first frame.
    @State private var profiles = ProfileStore()
    @State private var restorer = BackupRestorer()
    @State private var intro = LaunchIntro()

    init() {
        BackupFiles.removeTemporaryCopies()
        BackupFiles.removeOldInboxCopies()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Theme.accent)
                .environment(profiles)
                .environment(restorer)
                .environment(intro)
        }
        .modelContainer(for: NDFilter.self)
    }
}

struct RootView: View {
    @AppStorage(Prefs.sunMode) private var sunMode = false
    @Environment(ProfileStore.self) private var profiles
    @Environment(BackupRestorer.self) private var restorer
    @Environment(LaunchIntro.self) private var intro
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var context

    var body: some View {
        ZStack {
            switch RootContent(isHintConfirmed: intro.isHintConfirmed, isFileOpen: isFileOpen) {
            case .tabs:
                TabView {
                    Tab("Meter", systemImage: "camera.metering.spot") { MeterView() }
                    Tab("Filters", systemImage: "camera.filters") { InventoryView() }
                    Tab("Settings", systemImage: "slider.horizontal.3") { SettingsView() }
                }
                .transition(.opacity)
            case .hint:
                SafetyHint { intro.confirmHint() }.transition(.opacity)
            case .empty:
                Color.clear
            }
        }
        .background(Theme.bg, ignoresSafeAreaEdges: .all)
        // Only the button fades; the hint makes room for an opened file at once.
        .animation(.easeOut(duration: 0.25), value: intro.isHintConfirmed)
        .overlay { LaunchIntroOverlay() }
        .onAppear {
            applyScheme()
            intro.appear()
            if phase == .active { intro.begin() }
        }
        .onChange(of: isLight) { applyScheme() }
        .onChange(of: phase) {
            if phase == .active { intro.begin() }
            if phase == .background { intro.leave() }
        }
        .onChange(of: intro.isClearForCameraQuestion(isActive: phase == .active, isFileOpen: isFileOpen), initial: true) {
            intro.releaseCameraQuestion(isActive: phase == .active, isFileOpen: isFileOpen)
        }
        // A backup tapped in Files or Mail; this only asks.
        .onOpenURL { url in
            guard url.isFileURL else { return }
            intro.end()
            applyScheme() // The window of the question takes over the style.
            restorer.open(url, profiles: profiles, context: context)
        }
    }

    /// The question about an opened backup is on screen.
    private var isFileOpen: Bool { restorer.state != nil }

    /// The start sequence is dark; under Sun mode the app turns light just before it shows,
    /// and with it the status bar.
    private var isLight: Bool { sunMode && (intro.stage == .uncovering || intro.stage == .over) }

    /// Sets the interface style on the window itself – switching
    /// `preferredColorScheme` back and forth at runtime is unreliable.
    private func applyScheme() {
        let style: UIUserInterfaceStyle = isLight ? .light : .dark
        for scene in UIApplication.shared.connectedScenes {
            (scene as? UIWindowScene)?.windows.forEach { $0.overrideUserInterfaceStyle = style }
        }
    }
}

/// Shared user preferences (AppStorage keys).
enum Prefs {
    /// Id of the selected drone, built-in or own; resolve it with `ProfileStore.selected(id:)`.
    static let drone = "drone"
    static let fps = "fps"
    static let profile = "profile"
    /// Chosen aperture; only written for profiles with more than one aperture.
    static let aperture = "aperture"
    static let calibration = "calibration"
    /// High-contrast light theme for bright daylight.
    static let sunMode = "sunMode"
    /// Drone offers ISO in 1/3 stops in manual mode (default: full stops only).
    static let isoThirdStops = "isoThirdStops"
    /// The safety hint was confirmed on this phone. Not a setting: never part of a backup.
    static let safetyHintConfirmed = "safetyHintConfirmed"
    // Last inputs on the meter screen
    static let source = "source"
    static let droneShutter = "droneShutter"
    static let droneISO = "droneISO"
    static let droneFilter = "droneFilter"
    static let scene = "scene"
}
