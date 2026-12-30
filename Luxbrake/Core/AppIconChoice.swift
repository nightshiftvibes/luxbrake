import Foundation

/// The app icons the user can pick. The system stores the choice
/// (`UIApplication.alternateIconName`); the app keeps no copy of it.
enum AppIconChoice: CaseIterable {
    case new, classic

    /// The choice for the name the system reports; an unknown name counts as new.
    init(alternateIconName: String?) {
        self = Self.allCases.first { $0.alternateIconName == alternateIconName } ?? .new
    }

    /// Nil for the primary icon, else the name of the app icon set, which is also
    /// listed in the build setting ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES.
    var alternateIconName: String? {
        switch self {
        case .new: nil
        case .classic: "AppIconClassic"
        }
    }

    /// Image set for Settings, because app icon sets cannot be loaded as images.
    var previewImageName: String {
        switch self {
        case .new: "AppIconPreview"
        case .classic: "AppIconClassicPreview"
        }
    }
}
