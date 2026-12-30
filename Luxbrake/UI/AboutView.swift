import SwiftUI

/// Settings > About: the privacy promise all nightshiftvibes apps share, the limits of the app,
/// whose data and names it uses, and the app's page on the website.
struct AboutView: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The first four are worded the same in every app; the last one is about this app only.
    static let privacy: [(symbol: String, text: LocalizedStringResource)] = [
        ("iphone", "Your data stays on your device unless you choose to send it somewhere."),
        ("person.crop.circle.badge.xmark", "No account, no tracking, no ads."),
        ("hand.raised", "No Google, no Meta, no data brokers."),
        ("chevron.left.forwardslash.chevron.right", "Every line of code is open and honest."),
        ("camera", "The camera is only used to measure brightness. No images are saved."),
    ]

    /// An origin, not an authorship claim. English in every language.
    static let signature = "From the first light in Hamburg to the world"

    /// A section of the app's page on the website.
    enum WebSection: String { case privacy, support }

    /// Whether the app is shown in German to someone with these preferred languages, most
    /// wanted first. The language decides, not the region: "en-DE" is English.
    static func isGerman(_ preferredLanguages: [String]) -> Bool {
        Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: preferredLanguages).first == "de"
    }

    /// The website has the languages of the app: German, otherwise English.
    static func webPage(_ section: WebSection, for preferredLanguages: [String] = Locale.preferredLanguages) -> URL {
        URL(string: "https://nightshiftvibes.github.io/\(isGerman(preferredLanguages) ? "de/" : "")apps/luxbrake.html#\(section.rawValue)")!
    }

    /// "0.1 (1)"
    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "–") (\(info["CFBundleVersion"] as? String ?? "–"))"
    }

    var body: some View {
        Form {
            Section("Privacy") {
                ForEach(Self.privacy, id: \.symbol) { point in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        // Decoration only; very large text needs the full width.
                        if !typeSize.isAccessibilitySize {
                            Image(systemName: point.symbol)
                                .foregroundStyle(Theme.accent)
                                .frame(minWidth: 30)
                                .accessibilityHidden(true)
                        }
                        Text(point.text)
                    }
                }
            }

            Section("Safety and limits") {
                Text("The values are recommendations. Check the exposure in your flight app before you record, and measure again when the light changes.")
                Text("Choose filter and settings before take-off. Do not use the app while the drone is moving. To copy values from your flight app, let the drone hover safely first.")
                Text("Values marked “Not verified yet” in the settings may differ from those of your drone.")
            }

            Section {
                LabeledContent("Version") { Text(verbatim: Self.version) }
                Text("The camera values of the built-in drones come from public manufacturer data and, for the DJI Mini 5 Pro, also from readings in DJI Fly. The rest are assumptions, marked “Not verified yet”.")
                Text("The app uses no third-party libraries.")
                Text("Not affiliated with, or endorsed by, DJI.")
                Text(verbatim: "© 2026 nightshiftvibes.de")
                Text("The name Luxbrake and the app icons are not part of the open license. All rights reserved.")
            } header: {
                Text("Legal")
            }

            // The app itself loads nothing: a tap hands the address to iOS, which opens the browser.
            Section {
                Link("Privacy policy", destination: Self.webPage(.privacy))
                Link("Support", destination: Self.webPage(.support))
            } footer: {
                VStack(spacing: 6) {
                    Image(systemName: "sun.horizon").accessibilityHidden(true)
                    Text(verbatim: Self.signature)
                }
                .font(.footnote)
                .foregroundStyle(Theme.dim)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
