import SwiftUI
import XCTest
@testable import Luxbrake

/// The Meter header with a held reading: one row while everything fits by
/// shrinking, otherwise the camera lines below the EV value. The aperture at the
/// end of the camera line must stay readable in both layouts.
@MainActor
final class EVHeaderTests: XCTestCase {
    /// Screens of 375, 393 and 402 pt minus the padding of the Meter tab.
    private let widths: [CGFloat] = [343, 361, 370]
    private let evs = [9.9, 14.9]
    private let languages = ["de", "en"]

    private func header(ev: Double = 14.9, held: Bool = true, language: String = "de",
                        size: DynamicTypeSize, drone: String = "Mavic 3 Classic",
                        aperture: String = "5,6") -> some View {
        EVHeader(ev: ev, isHeld: held, droneName: drone,
                 cameraSummary: "120 fps · D-Log M · f/\(aperture)")
            .environment(\.locale, Locale(identifier: language))
            .environment(\.dynamicTypeSize, size)
    }

    private func height(_ view: some View, width: CGFloat) -> CGFloat {
        UIHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: width, height: .infinity)).height
    }

    private func picture(_ view: some View, width: CGFloat) throws -> Data {
        let renderer = ImageRenderer(content: view.frame(width: width))
        renderer.scale = 2
        return try XCTUnwrap(renderer.uiImage?.pngData())
    }

    /// With "gehalten" the row fits only by shrinking the camera lines.
    func testStandardSizesKeepOneRow() {
        for size in DynamicTypeSize.allCases where !size.isAccessibilitySize {
            XCTAssertLessThanOrEqual(height(header(size: size), width: 343),
                                     height(header(held: false, size: size), width: 343), "\(size)")
        }
    }

    func testCameraLinesMoveBelowAtAccessibilitySizes() {
        let oneRow = height(header(held: false, size: .large), width: 343)
        for size in DynamicTypeSize.allCases where size.isAccessibilitySize {
            XCTAssertGreaterThan(height(header(size: size), width: 343), oneRow + 20, "\(size)")
        }
    }

    /// A cut-off line ends in "…" and looks the same whatever its last character
    /// is, so another last digit or letter of the same width must change the picture.
    func testCameraLinesAreNeverCutOff() throws {
        for width in widths {
            for language in languages {
                for ev in evs {
                    for size in DynamicTypeSize.allCases {
                        let context = "\(width) pt, \(language), EV \(ev), \(size)"
                        let shown = try picture(header(ev: ev, language: language, size: size), width: width)
                        XCTAssertNotEqual(shown, try picture(
                            header(ev: ev, language: language, size: size, aperture: "5,8"), width: width),
                            "aperture cut off: \(context)")
                        XCTAssertNotEqual(shown, try picture(
                            header(ev: ev, language: language, size: size, drone: "Mavic 3 Classiz"), width: width),
                            "drone name cut off: \(context)")
                    }
                }
            }
        }
    }

    /// "gehalten" must not wrap inside the row, whatever the width: the height is
    /// that of a row with room to spare or that of the stacked layout.
    func testHeldLabelStaysOnOneLine() {
        for ev in evs {
            let view = header(ev: ev, size: .accessibility4)
            let row = height(view, width: 1000), stacked = height(view, width: 300)
            XCTAssertGreaterThan(stacked, row)
            for width in stride(from: CGFloat(343), through: 420, by: 1) {
                let actual = height(view, width: width)
                XCTAssertTrue(actual <= row + 0.5 || abs(actual - stacked) <= 0.5,
                              "\(width) pt, EV \(ev): height \(actual), row \(row), stacked \(stacked)")
            }
        }
    }
}
