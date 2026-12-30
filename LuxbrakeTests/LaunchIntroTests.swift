import AVFoundation
import SwiftUI
import XCTest
@testable import Luxbrake

/// The time of the start sequence, when it shows, and what the camera does meanwhile.
@MainActor
final class LaunchIntroTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_767_268_800)

    /// Draws frames at 60 fps until `seconds` of the sequence are over, then lets the pending changes happen.
    @discardableResult
    private func play(_ intro: LaunchIntro, from now: Date? = nil, seconds: Double, isReduced: Bool = false) async -> CGPoint? {
        var ring: CGPoint?
        for i in 0...Int((seconds * 60).rounded()) {
            ring = intro.moment(at: (now ?? start) + Double(i) / 60, isReduced: isReduced).ring
        }
        for _ in 0..<20 { await Task.yield() }
        return ring
    }

    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "LaunchIntroTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: Clock

    func testAStallAdvancesByOneFrameOnly() {
        var clock = LaunchIntroClock()
        XCTAssertEqual(clock.advance(to: start), 0)
        XCTAssertEqual(clock.advance(to: start + 0.01), 0.01, accuracy: 1e-6)
        XCTAssertEqual(clock.advance(to: start + 3.01), 0.01 + 1.0 / 30, accuracy: 1e-6)
        XCTAssertEqual(clock.advance(to: start + 3.02), 0.02 + 1.0 / 30, accuracy: 1e-6)
    }

    func testTimeNeverRunsBackwards() {
        var clock = LaunchIntroClock()
        _ = clock.advance(to: start)
        let t = clock.advance(to: start + 0.02)
        XCTAssertEqual(clock.advance(to: start - 5), t)
        XCTAssertGreaterThanOrEqual(clock.advance(to: start - 4.99), t)
    }

    // MARK: Frames

    /// The pixels of a frame, four bytes each: red, green, blue, opacity.
    private func pixels(_ frame: LaunchIntroFrame) throws -> [[UInt8]] {
        let renderer = ImageRenderer(content: frame.frame(width: 402, height: 874))
        renderer.scale = 0.5
        let image = try XCTUnwrap(renderer.cgImage)
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return stride(from: 0, to: bytes.count, by: 4).map { Array(bytes[$0..<$0 + 4]) }
    }

    func testTheFirstFrameIsTheFlatColourOfTheLaunchScreen() throws {
        let color = try XCTUnwrap(UIColor(named: "LaunchBackground"))
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let launch = [r, g, b, a].map { Int(($0 * 255).rounded()) }
        XCTAssertEqual(launch, [10, 13, 24, 255])
        for isReduced in [false, true] {
            let off = try pixels(LaunchIntroFrame(t: 0, isReduced: isReduced)).filter { pixel in
                zip(pixel, launch).contains { abs(Int($0) - $1) > 1 }
            }
            XCTAssertEqual(off.count, 0, "reduced: \(isReduced), e.g. \(off.first ?? [])")
        }
    }

    func testTheLastFrameIsClear() throws {
        for isReduced in [false, true] {
            let end = isReduced ? LaunchIntroFrame.reducedDuration : LaunchIntroFrame.duration
            XCTAssertTrue(try pixels(LaunchIntroFrame(t: end - 0.5, isReduced: isReduced)).contains { $0[3] > 200 })
            let left = try pixels(LaunchIntroFrame(t: end, isReduced: isReduced)).filter { $0[3] > 0 }
            XCTAssertEqual(left.count, 0, "reduced: \(isReduced)")
        }
    }

    func testInTheMiddleOfTheReducedFadeTheNightIsHalfClear() throws {
        let t = (LaunchIntroFrame.reducedUncover + LaunchIntroFrame.reducedDuration) / 2
        let corner = try XCTUnwrap(pixels(LaunchIntroFrame(t: t, isReduced: true)).first)
        XCTAssertEqual(Double(corner[3]), 127.5, accuracy: 3)
    }

    /// The logo has become the spot ring; nothing else is left.
    func testTheLastFrameWithARingShowsOnlyTheRing() throws {
        let ring = CGPoint(x: 201, y: 234)
        let frame = try pixels(LaunchIntroFrame(t: LaunchIntroFrame.duration, target: ring))
        // The pictures are half as large as the screen: 201 pixels in a row.
        let distances = frame.enumerated().filter { $0.element[3] > 100 }.map { i, _ in
            hypot((Double(i % 201) + 0.5) * 2 - ring.x, (Double(i / 201) + 0.5) * 2 - ring.y)
        }
        XCTAssertGreaterThan(distances.count, 40)
        for distance in distances { XCTAssertEqual(distance, 23, accuracy: 3) }
        let far = frame.enumerated().filter { i, pixel in
            pixel[3] > 0 && hypot(Double(i % 201) * 2 - ring.x, Double(i / 201) * 2 - ring.y) > 30
        }
        XCTAssertEqual(far.count, 0)
    }

    // MARK: Show, skip, end

    func testRunsFromTheFirstActiveMomentToTheEnd() async {
        let intro = LaunchIntro()
        await play(intro, seconds: 5)
        XCTAssertEqual(intro.stage, .waiting, "no time passes before the app is in front")
        intro.begin()
        await play(intro, from: start + 9, seconds: 1.5)
        XCTAssertEqual(intro.stage, .running)
        await play(intro, from: start + 10.5, seconds: 0.6)
        XCTAssertEqual(intro.stage, .uncovering)
        await play(intro, from: start + 11.1, seconds: 0.5)
        XCTAssertEqual(intro.stage, .over)
    }

    func testReduceMotionEndsEarlier() async {
        let intro = LaunchIntro()
        intro.begin()
        await play(intro, seconds: 0.9, isReduced: true)
        XCTAssertEqual(intro.stage, .running)
        await play(intro, from: start + 0.9, seconds: 0.3, isReduced: true)
        XCTAssertEqual(intro.stage, .uncovering)
        await play(intro, from: start + 1.2, seconds: 0.4, isReduced: true)
        XCTAssertEqual(intro.stage, .over)
    }

    func testOnceOverItNeverComesBack() async {
        let intro = LaunchIntro()
        intro.begin()
        intro.end() // a tap
        XCTAssertEqual(intro.stage, .over)
        intro.leave()
        intro.appear(limit: 0)
        intro.begin()
        await play(intro, seconds: 1)
        XCTAssertEqual(intro.stage, .over)
    }

    func testAFileBeforeTheFirstActiveMomentLeavesNoSequence() {
        let intro = LaunchIntro()
        intro.appear()
        intro.end()
        intro.begin()
        XCTAssertEqual(intro.stage, .over)
    }

    func testLeavingTheAppEndsARunningSequenceOnly() {
        let intro = LaunchIntro()
        intro.leave()
        XCTAssertEqual(intro.stage, .waiting, "a cold start may pass through the background")
        intro.begin()
        intro.leave()
        XCTAssertEqual(intro.stage, .over)
    }

    func testTheTimeLimitNeedsNoFrames() async throws {
        XCTAssertEqual(LaunchIntro.limit, 6)
        for begins in [true, false] {
            let intro = LaunchIntro()
            intro.appear(limit: 0.2)
            if begins { intro.begin() }
            XCTAssertNotEqual(intro.stage, .over)
            try await Task.sleep(for: .seconds(0.6))
            XCTAssertEqual(intro.stage, .over)
        }
    }

    /// Reports every update with its animation. A UIKit view, because SwiftUI does not hand the
    /// animation to a view that draws nothing, such as `Color.clear`.
    private struct Probe: UIViewRepresentable {
        let isOver: Bool
        let updated: (Bool, Animation?) -> Void

        func makeUIView(context: Context) -> UIView { UIView() }
        func updateUIView(_ view: UIView, context: Context) { updated(isOver, context.transaction.animation) }
    }

    private struct ProbeScreen: View {
        let intro: LaunchIntro
        let updated: (Bool, Animation?) -> Void

        var body: some View { Probe(isOver: intro.stage == .over, updated: updated) }
    }

    func testTheTimeLimitFadesLikeATap() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for byTap in [true, false] {
            let intro = LaunchIntro(defaults: defaults)
            let shown = expectation(description: "shown, by tap: \(byTap)")
            let ended = expectation(description: "ended, by tap: \(byTap)")
            shown.assertForOverFulfill = false
            ended.assertForOverFulfill = false
            var animations: [Animation?] = []
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: ProbeScreen(intro: intro) { isOver, animation in
                if isOver { animations.append(animation) }
                (isOver ? ended : shown).fulfill()
            })
            window.isHidden = false
            await fulfillment(of: [shown], timeout: 30)
            XCTAssertEqual(animations, [], "not over yet")
            if byTap { intro.fadeOut() } else { intro.appear(limit: 0.05) }
            await fulfillment(of: [ended], timeout: 30)
            XCTAssertEqual(intro.stage, .over)
            XCTAssertEqual(animations.first, .easeOut(duration: 0.2), "by tap: \(byTap), \(animations)")
            window.isHidden = true
            window.windowScene = nil
        }
    }

    // MARK: Landing

    func testTheTargetIsFixedWhenTheLogoSetsOff() async {
        let ring = CGPoint(x: 201, y: 234)
        let intro = LaunchIntro()
        intro.begin()
        await play(intro, seconds: 1)
        intro.ring = ring // measured late, but in time
        var landing = await play(intro, from: start + 1, seconds: 0.85)
        XCTAssertEqual(landing, ring)
        intro.ring = nil
        landing = await play(intro, from: start + 1.85, seconds: 0.2)
        XCTAssertEqual(landing, ring)
    }

    func testARingThatComesTooLateIsIgnored() async {
        let intro = LaunchIntro()
        intro.begin()
        await play(intro, seconds: 1.85)
        intro.ring = CGPoint(x: 201, y: 234)
        let landing = await play(intro, from: start + 1.85, seconds: 0.2)
        XCTAssertNil(landing)
    }

    // MARK: Camera question

    func testTheQuestionWaitsForTheEndTheFileAndTheFront() {
        defaults.set(true, forKey: Prefs.safetyHintConfirmed)
        let intro = LaunchIntro(defaults: defaults)
        intro.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertFalse(intro.mayAskForCamera, "waiting")
        intro.begin()
        intro.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertFalse(intro.mayAskForCamera, "running")
        intro.end()
        intro.releaseCameraQuestion(isActive: true, isFileOpen: true)
        XCTAssertFalse(intro.mayAskForCamera, "a backup is open")
        intro.releaseCameraQuestion(isActive: false, isFileOpen: false)
        XCTAssertFalse(intro.mayAskForCamera, "not in front")
        intro.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertTrue(intro.mayAskForCamera)
        intro.releaseCameraQuestion(isActive: true, isFileOpen: true)
        XCTAssertTrue(intro.mayAskForCamera, "never taken back")
    }

    // MARK: Safety hint

    /// What the app shows with these two.
    private func content(_ intro: LaunchIntro, isFileOpen: Bool = false) -> RootContent {
        RootContent(isHintConfirmed: intro.isHintConfirmed, isFileOpen: isFileOpen)
    }

    func testTheTabsNeedTheConfirmedHint() {
        XCTAssertEqual(RootContent(isHintConfirmed: false, isFileOpen: false), .hint)
        XCTAssertEqual(RootContent(isHintConfirmed: false, isFileOpen: true), .empty)
        XCTAssertEqual(RootContent(isHintConfirmed: true, isFileOpen: false), .tabs)
        XCTAssertEqual(RootContent(isHintConfirmed: true, isFileOpen: true), .tabs)
    }

    func testTheSequenceClearsOntoTheHintOrTheTabs() async {
        for (isConfirmed, expected) in [(false, RootContent.hint), (true, .tabs)] {
            defaults.set(isConfirmed, forKey: Prefs.safetyHintConfirmed)
            let intro = LaunchIntro(defaults: defaults)
            XCTAssertEqual(content(intro), expected, "waiting")
            intro.begin()
            XCTAssertEqual(content(intro), expected, "running")
            await play(intro, seconds: 2.1)
            XCTAssertEqual(intro.stage, .uncovering)
            XCTAssertEqual(content(intro), expected, "uncovering")
            intro.end()
            XCTAssertEqual(content(intro), expected, "over")
        }
    }

    /// The view releases the question when `isClearForCameraQuestion` turns true, so the button
    /// alone has to turn it.
    func testTheButtonReleasesTheCameraQuestion() {
        let intro = LaunchIntro(defaults: defaults)
        intro.begin()
        intro.end()
        XCTAssertFalse(intro.isClearForCameraQuestion(isActive: true, isFileOpen: false))
        intro.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertFalse(intro.mayAskForCamera, "not confirmed")

        intro.confirmHint()
        XCTAssertEqual(content(intro), .tabs)
        XCTAssertTrue(intro.isClearForCameraQuestion(isActive: true, isFileOpen: false))
        XCTAssertFalse(intro.mayAskForCamera, "only the release decides")
        intro.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertTrue(intro.mayAskForCamera)
    }

    /// VoiceOver reaches the button under the sequence.
    func testAHintConfirmedDuringTheSequenceStillWaitsForItsEnd() {
        let intro = LaunchIntro(defaults: defaults)
        intro.begin()
        intro.confirmHint()
        XCTAssertFalse(intro.isClearForCameraQuestion(isActive: true, isFileOpen: false))
        intro.end()
        XCTAssertTrue(intro.isClearForCameraQuestion(isActive: true, isFileOpen: false))
    }

    func testAnOpenedFileGoesBeforeTheHint() {
        let intro = LaunchIntro(defaults: defaults)
        intro.end()
        XCTAssertEqual(content(intro, isFileOpen: true), .empty)
        intro.releaseCameraQuestion(isActive: true, isFileOpen: true)
        // The file is closed: first the hint, then the camera.
        XCTAssertEqual(content(intro), .hint)
        intro.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertFalse(intro.mayAskForCamera)
        // A file that opens as the hint is confirmed still goes before the camera.
        intro.confirmHint()
        intro.releaseCameraQuestion(isActive: true, isFileOpen: true)
        XCTAssertFalse(intro.mayAskForCamera)
        intro.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertTrue(intro.mayAskForCamera)
    }

    func testOnlyTheButtonConfirmsTheHintAndForGood() {
        let first = LaunchIntro(defaults: defaults)
        first.begin()
        first.end()
        first.leave()
        XCTAssertEqual(content(first), .hint, "back from the background")
        XCTAssertNil(defaults.object(forKey: Prefs.safetyHintConfirmed))

        let second = LaunchIntro(defaults: defaults)
        second.end()
        XCTAssertEqual(content(second), .hint, "next start")
        second.confirmHint()

        let third = LaunchIntro(defaults: defaults)
        XCTAssertEqual(content(third), .tabs)
        third.end()
        third.releaseCameraQuestion(isActive: true, isFileOpen: false)
        XCTAssertTrue(third.mayAskForCamera)
    }

    /// The box around everything pure magenta in the window, in points.
    private func magentaBox(in window: UIWindow) throws -> CGRect {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let picture = try XCTUnwrap(image.cgImage)
        let width = picture.width, height = picture.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        var box = CGRect.null
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if bytes[i] > 200, bytes[i + 1] < 60, bytes[i + 2] > 200 {
                    box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
        return box
    }

    /// On the screen of an iPhone SE the text needs no scrolling at the default size. At the
    /// largest size it scrolls, and the button keeps its place below it.
    func testTheHintFitsASmallScreen() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        func scrollView(in view: UIView) -> UIScrollView? {
            view as? UIScrollView ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        for language in ["en", "de"] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
                window.rootViewController = UIHostingController(rootView: SafetyHint {}
                    .environment(\.locale, Locale(identifier: language))
                    .environment(\.dynamicTypeSize, size)
                    .tint(Color(red: 1, green: 0, blue: 1)))
                window.isHidden = false
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                let scroll = try XCTUnwrap(scrollView(in: window))
                let insets = scroll.adjustedContentInset
                let visible = scroll.bounds.height - insets.top - insets.bottom
                let context = "\(language) \(size): text \(scroll.contentSize.height), visible \(visible)"
                XCTAssertGreaterThan(insets.bottom, 40, "the button, \(context)")
                XCTAssertGreaterThan(visible, 300, context)
                if size == .large {
                    XCTAssertLessThanOrEqual(scroll.contentSize.height, visible, context)
                } else {
                    XCTAssertGreaterThan(scroll.contentSize.height, visible, context)
                }
                // The whole button, with some room to every edge; nothing else takes the tint.
                let button = try magentaBox(in: window)
                XCTAssertTrue(window.bounds.insetBy(dx: 10, dy: 8).contains(button), "button \(button), \(context)")
                XCTAssertGreaterThan(button.width, 300, "button \(button), \(context)")
                XCTAssertGreaterThanOrEqual(button.height, 44, "button \(button), \(context)")
                window.isHidden = true
                window.windowScene = nil
            }
        }
    }

    // MARK: Camera start

    /// What the view does along the way: it acts at first and whenever the value changes.
    private func actions(_ steps: [(MeterView.Source, Bool, AVAuthorizationStatus)]) -> [MeterTask.Action] {
        var last: MeterTask?, actions: [MeterTask.Action] = []
        for (source, mayAsk, access) in steps {
            let task = MeterTask(source: source, mayAsk: mayAsk, access: access)
            if task != last { actions.append(task.action) }
            last = task
        }
        return actions
    }

    func testAnUndecidedCameraStartsOnceAfterTheSequence() {
        XCTAssertEqual(actions([(.phone, false, .notDetermined), (.phone, true, .notDetermined), (.phone, true, .authorized)]),
                       [.wait, .start])
        XCTAssertEqual(actions([(.phone, false, .notDetermined), (.phone, true, .notDetermined), (.phone, true, .denied)]),
                       [.wait, .start])
    }

    func testADecidedCameraStartsAtOnceAndOnlyOnce() {
        for access in [AVAuthorizationStatus.authorized, .denied, .restricted] {
            XCTAssertEqual(actions([(.phone, false, access), (.phone, true, access)]), [.start])
        }
    }

    func testSwitchingTheSourceWhileWaiting() {
        // Away and back before the end: still one start, after it.
        XCTAssertEqual(actions([(.phone, false, .notDetermined), (.drone, false, .notDetermined),
                                (.phone, false, .notDetermined), (.phone, true, .notDetermined)]), [.wait, .stop, .wait, .start])
        // Away over the end: no question until the camera is needed.
        XCTAssertEqual(actions([(.phone, false, .notDetermined), (.scene, false, .notDetermined),
                                (.scene, true, .notDetermined), (.phone, true, .notDetermined)]), [.wait, .stop, .start])
    }
}
