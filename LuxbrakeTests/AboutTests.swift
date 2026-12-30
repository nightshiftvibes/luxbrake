import XCTest
@testable import Luxbrake

/// The shared texts of the About page and what the App Store reads from the app bundle.
final class AboutTests: XCTestCase {
    private func text(_ resource: LocalizedStringResource, _ language: String) -> String {
        var resource = resource
        resource.locale = Locale(identifier: language)
        return String(localized: resource)
    }

    /// The wording is the same in every nightshiftvibes app, so that all make the same promise.
    func testThePrivacyPromiseIsWordedAsInEveryApp() {
        XCTAssertEqual(AboutView.privacy.map { text($0.text, "en") }, [
            "Your data stays on your device unless you choose to send it somewhere.",
            "No account, no tracking, no ads.",
            "No Google, no Meta, no data brokers.",
            "Every line of code is open and honest.",
            "The camera is only used to measure brightness. No images are saved.",
        ])
        XCTAssertEqual(AboutView.privacy.map { text($0.text, "de") }, [
            "Deine Daten bleiben auf deinem Gerät, außer du schickst sie selbst woanders hin.",
            "Kein Konto, kein Tracking, keine Werbung.",
            "Kein Google, kein Meta, keine Datenhändler.",
            "Jede Zeile Code ist offen und ehrlich.",
            "Die Kamera wird nur zur Helligkeitsmessung genutzt. Es werden keine Bilder gespeichert.",
        ])
        XCTAssertEqual(AboutView.signature, "From the first light in Hamburg to the world")
    }

    func testTheLinksFollowTheLanguageOfTheAppNotTheRegion() {
        XCTAssertFalse(AboutView.isGerman(["en-DE"]), "English, region Germany")
        XCTAssertTrue(AboutView.isGerman(["de-AT"]))
        XCTAssertTrue(AboutView.isGerman(["fr-FR", "de-DE"]), "the first language the app has")
        XCTAssertFalse(AboutView.isGerman(["fr-FR"]), "a language the app does not have")

        func links(_ languages: String...) -> [String] {
            [AboutView.WebSection.privacy, .support].map { AboutView.webPage($0, for: languages).absoluteString }
        }
        XCTAssertEqual(links("en-DE"), ["https://nightshiftvibes.github.io/apps/luxbrake.html#privacy",
                                        "https://nightshiftvibes.github.io/apps/luxbrake.html#support"])
        XCTAssertEqual(links("de-AT"), ["https://nightshiftvibes.github.io/de/apps/luxbrake.html#privacy",
                                        "https://nightshiftvibes.github.io/de/apps/luxbrake.html#support"])

        // Without a list: the language this test run shows the app in.
        XCTAssertEqual(AboutView.isGerman(Locale.preferredLanguages), Bundle.main.preferredLocalizations.first == "de")
        XCTAssertEqual(AboutView.webPage(.privacy), AboutView.webPage(.privacy, for: Locale.preferredLanguages))
    }

    func testTheVersionComesFromTheBundle() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let version = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
        let build = try XCTUnwrap(info["CFBundleVersion"] as? String)
        XCTAssertEqual(AboutView.version, "\(version) (\(build))")
    }

    func testThePrivacyManifestIsInTheAppAndDeclaresExactlyWhatIsUsed() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        XCTAssertEqual(Set(manifest.keys), ["NSPrivacyTracking", "NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes", "NSPrivacyAccessedAPITypes"])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((manifest["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0)
        let apis = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(apis.count, 2)
        let reasons = try Dictionary(uniqueKeysWithValues: apis.map {
            (try XCTUnwrap($0["NSPrivacyAccessedAPIType"] as? String), try XCTUnwrap($0["NSPrivacyAccessedAPITypeReasons"] as? [String]))
        })
        XCTAssertEqual(reasons, [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1"],
        ])
    }

    func testTheAppDeclaresNoEncryption() throws {
        let value = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption"))
        XCTAssertTrue(value as AnyObject === kCFBooleanFalse, "a boolean, not a text or a number")
    }
}
