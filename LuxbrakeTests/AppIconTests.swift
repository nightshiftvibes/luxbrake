import UIKit
import XCTest
@testable import Luxbrake

final class AppIconTests: XCTestCase {
    func testChoiceMapsToAlternateIconNameAndBack() {
        XCTAssertNil(AppIconChoice.new.alternateIconName)
        XCTAssertEqual(AppIconChoice.classic.alternateIconName, "AppIconClassic")
        XCTAssertEqual(AppIconChoice(alternateIconName: nil), .new)
        XCTAssertEqual(AppIconChoice(alternateIconName: "AppIconClassic"), .classic)
    }

    func testUnknownNameCountsAsNew() {
        XCTAssertEqual(AppIconChoice(alternateIconName: "AppIconRetired"), .new)
    }

    /// The name in the code must match the build setting and the app icon set.
    func testBuiltAppListsTheClassicIcon() throws {
        let icons = try XCTUnwrap(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        XCTAssertEqual(Array(alternates.keys), ["AppIconClassic"])
    }

    func testPreviewImagesLoad() {
        for choice in AppIconChoice.allCases {
            XCTAssertNotNil(UIImage(named: choice.previewImageName), choice.previewImageName)
        }
    }
}
