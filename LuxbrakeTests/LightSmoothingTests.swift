import XCTest
@testable import Luxbrake

/// The meter reads five times a second; so do these tests.
final class LightSmoothingTests: XCTestCase {
    /// Returns the shown value after each reading.
    @discardableResult
    private func feed(_ smoothing: inout LightSmoothing, _ readings: [Double]) -> [Double] {
        readings.map { reading in
            smoothing.add(reading)
            return smoothing.stable ?? .nan
        }
    }

    /// Repeatable noise of up to ±0.1 EV around a value.
    private func noise(around value: Double, count: Int, seed: UInt64) -> [Double] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return value - 0.1 + 0.2 * Double(state >> 33) / Double(1 << 31)
        }
    }

    private func changes(_ shown: [Double]) -> Int { zip(shown, shown.dropFirst()).count { $0 != $1 } }

    func testTheFirstReadingShowsAtOnce() {
        var smoothing = LightSmoothing()
        XCTAssertNil(smoothing.stable)
        XCTAssertEqual(feed(&smoothing, [13]), [13])
    }

    func testALargeStepEndsAtTheNewValue() throws {
        var smoothing = LightSmoothing()
        feed(&smoothing, Array(repeating: 8, count: 20))
        let shown = feed(&smoothing, Array(repeating: 12, count: 40))
        XCTAssertEqual(try XCTUnwrap(shown.last), 12, accuracy: 0.05)
        XCTAssertGreaterThan(shown[4], 10, "follows on the way")
        XCTAssertEqual(shown[30], 12, accuracy: 0.05, "after 6 s")
    }

    func testAStepOfAThirdEndsAtTheNewValue() throws {
        var smoothing = LightSmoothing()
        feed(&smoothing, Array(repeating: 13, count: 20))
        let shown = feed(&smoothing, Array(repeating: 13.3, count: 40))
        XCTAssertEqual(try XCTUnwrap(shown.last), 13.3, accuracy: 0.05)
        XCTAssertEqual(shown[21], 13.3, accuracy: 0.05, "after about 4 s")
        XCTAssertEqual(changes([13] + shown), 1, "one step, no crawling")
    }

    func testNoiseDoesNotMoveTheValue() throws {
        for seed in 1...40 as ClosedRange<UInt64> {
            var smoothing = LightSmoothing()
            let shown = feed(&smoothing, noise(around: 13, count: 300, seed: seed))
            // The first reading is raw; it is corrected once, then nothing moves for a minute.
            XCTAssertLessThanOrEqual(changes(shown), 1, "seed \(seed)")
            XCTAssertEqual(try XCTUnwrap(shown.last), 13, accuracy: 0.1, "seed \(seed)")
        }
    }

    /// Two minutes of light that comes and goes a little, from every starting point.
    func testASlowWobbleDoesNotMoveTheValue() {
        func sine(_ height: Double, period: Double, shift: Double) -> [Double] {
            (0..<600).map { (reading: Int) -> Double in
                let turns: Double = Double(reading) * 0.2 / period + shift
                return 13 + height * sin(2 * Double.pi * turns)
            }
        }
        for shift in 0..<20 {
            for (height, period) in [(0.12, 6.0), (0.14, 10.0)] {
                var smoothing = LightSmoothing()
                let shown = feed(&smoothing, sine(height, period: period, shift: Double(shift) / 20))
                XCTAssertLessThanOrEqual(changes(shown), 2, "±\(height) EV in \(period) s, shift \(shift)")
            }
        }
        for shift in 0..<30 {
            var smoothing = LightSmoothing()
            let shown = feed(&smoothing, (0..<600).map { (reading: Int) -> Double in
                (reading + shift) / 15 % 2 == 0 ? 13 : 13.2
            })
            XCTAssertLessThanOrEqual(changes(shown), 2, "two levels, shift \(shift)")
        }
    }

    func testSlowDriftIsFollowedInSmallSteps() {
        var smoothing = LightSmoothing()
        // 1 EV in 50 s, as at sunset.
        let light = (0..<250).map { 12 - Double($0) * 0.004 }
        let shown = feed(&smoothing, light)
        for (value, light) in zip(shown, light) { XCTAssertEqual(value, light, accuracy: 0.35) }
        XCTAssertLessThanOrEqual(changes(shown), 10)
    }

    func testReadingsThatAreNotFiniteAreIgnored() throws {
        var smoothing = LightSmoothing()
        let shown = feed(&smoothing, [13, .nan, .infinity] + Array(repeating: 10, count: 40))
        XCTAssertEqual(Array(shown.prefix(3)), [13, 13, 13])
        XCTAssertEqual(try XCTUnwrap(shown.last), 10, accuracy: 0.05)
    }

    func testAFirstReadingThatIsNotFiniteShowsNothing() {
        var smoothing = LightSmoothing()
        smoothing.add(.nan)
        XCTAssertNil(smoothing.stable)
        XCTAssertEqual(feed(&smoothing, [12]), [12])
    }

    func testARestartForgetsTheOldValue() {
        var smoothing = LightSmoothing()
        feed(&smoothing, Array(repeating: 8, count: 20))
        smoothing = LightSmoothing()
        XCTAssertNil(smoothing.ev)
        XCTAssertNil(smoothing.stable)
        XCTAssertEqual(feed(&smoothing, [12]), [12])
    }
}
