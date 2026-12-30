import Observation
import SwiftUI

/// What the app shows, under the start sequence and after it.
enum RootContent {
    /// Confirmed: the tabs, always.
    case tabs
    /// Not confirmed: the safety hint in place of the tabs. They are not built, so nothing of
    /// them shows, the camera stays off and VoiceOver does not find them.
    case hint
    /// Not confirmed, and the question about an opened backup goes first.
    case empty

    init(isHintConfirmed: Bool, isFileOpen: Bool) {
        self = isHintConfirmed ? .tabs : isFileOpen ? .empty : .hint
    }
}

/// Plays the start sequence once per cold start, over the app, which starts underneath at once.
/// Held by the app, so it stays over when a window comes back.
@MainActor @Observable
final class LaunchIntro {
    enum Stage {
        /// The night is up, but the app is not in front yet.
        case waiting
        case running
        /// The night begins to clear, the app shows through.
        case uncovering
        case over
    }

    /// Seconds after which it is gone in any case.
    nonisolated static let limit = 6.0

    private(set) var stage = Stage.waiting
    /// The system question about the camera waits for this. Never taken back.
    private(set) var mayAskForCamera = false

    /// Centre of the spot ring of the Meter tab in the window, nil while there is none, as
    /// before the safety hint is confirmed.
    @ObservationIgnored var ring: CGPoint?
    /// Where the logo goes. Fixed when it sets off, so that it neither jumps nor turns back.
    @ObservationIgnored private var landing: CGPoint??
    @ObservationIgnored private var clock = LaunchIntroClock()
    @ObservationIgnored private var limit: Task<Void, Never>?

    /// The user has tapped the button of the safety hint, now or at an earlier start.
    private(set) var isHintConfirmed: Bool
    @ObservationIgnored private let defaults: UserDefaults

    /// - Parameter defaults: holds `Prefs.safetyHintConfirmed`.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isHintConfirmed = defaults.bool(forKey: Prefs.safetyHintConfirmed)
    }

    /// The app is on screen for the first time. From here on the sequence has at most
    /// `seconds`, whatever happens to the frames.
    func appear(limit seconds: Double = LaunchIntro.limit) {
        guard stage != .over, limit == nil else { return }
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.fadeOut() }
        }
    }

    func begin() {
        if stage == .waiting { stage = .running }
    }

    /// The user left the app; nothing is left to play when they come back.
    func leave() {
        if stage != .waiting { end() }
    }

    /// Finished, skipped, out of time or in the way of an opened file.
    func end() {
        guard stage != .over else { return }
        stage = .over
        limit?.cancel()
        limit = nil
    }

    /// Ends early, by a tap or the time limit: what is left of the night fades.
    func fadeOut() {
        withAnimation(.easeOut(duration: 0.2)) { end() }
    }

    func confirmHint() {
        isHintConfirmed = true
        defaults.set(true, forKey: Prefs.safetyHintConfirmed)
    }

    /// The camera question may come after the sequence and the safety hint, but not over the
    /// question about an opened backup. The view watches this one value and releases the
    /// question when it turns true.
    func isClearForCameraQuestion(isActive: Bool, isFileOpen: Bool) -> Bool {
        stage == .over && isHintConfirmed && isActive && !isFileOpen
    }

    func releaseCameraQuestion(isActive: Bool, isFileOpen: Bool) {
        if isClearForCameraQuestion(isActive: isActive, isFileOpen: isFileOpen) { mayAskForCamera = true }
    }

    /// What to draw in the frame at `now`.
    func moment(at now: Date, isReduced: Bool) -> (t: Double, ring: CGPoint?) {
        guard stage == .running || stage == .uncovering else { return (clock.t, landing ?? ring) }
        let t = clock.advance(to: now)
        if t >= LaunchIntroFrame.departure, landing == nil { landing = .some(ring) }
        // Called while a view is drawn, so the change has to wait.
        if t >= (isReduced ? LaunchIntroFrame.reducedDuration : LaunchIntroFrame.duration) {
            Task { end() }
        } else if stage == .running, t >= (isReduced ? LaunchIntroFrame.reducedUncover : LaunchIntroFrame.uncover.0) {
            Task { if stage == .running { stage = .uncovering } }
        }
        return (t, landing ?? ring)
    }
}

/// Covers the whole screen and leaves nothing behind at the end.
struct LaunchIntroOverlay: View {
    @Environment(LaunchIntro.self) private var intro
    @Environment(\.accessibilityReduceMotion) private var isReduced
    @Environment(\.accessibilityVoiceOverEnabled) private var hasVoiceOver

    var body: some View {
        ZStack {
            if intro.stage != .over {
                GeometryReader { geo in
                    TimelineView(.animation(paused: intro.stage == .waiting)) { line in
                        let now = intro.moment(at: line.date, isReduced: isReduced)
                        let origin = geo.frame(in: .global).origin
                        LaunchIntroFrame(t: now.t, target: now.ring.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) },
                                         isReduced: isReduced)
                    }
                }
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { intro.fadeOut() }
                // VoiceOver may activate a control by touching it.
                .allowsHitTesting(!hasVoiceOver)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
    }
}
