import Foundation

// Drone profile format, schemaVersion 1.
// One profile = one camera. The same JSON shape is the later export format, so
// these rules are frozen with v1: new fields are optional and additive, unknown
// keys are ignored, unknown enum values are kept as `.unknown(String)`.
// A profile holds camera facts only: no calibration, inventory, location,
// device ids, timestamps or app name.

struct DroneProfile: Codable, Equatable {
    /// The highest schema version this app can read.
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    /// Built-in profiles: a reserved lowercase slug. User copies: a UUID string.
    var id: String
    var name: String
    /// Id of the profile a user copy was made from.
    var basedOn: String?
    var video: Video

    struct Video: Codable, Equatable {
        /// Apertures the user can set; one value for a fixed aperture.
        var aperture: SourcedValues<Double>
        /// ISO steps the drone offers in manual mode. Information only; the
        /// user's third-stop toggle wins.
        var isoManualSteps: SourcedValue<ISOStepSize>
        var colorProfiles: [ColorProfileSpec]
        /// Shutter denominators (1/x), fastest first, for all frame rates.
        var shutters: SourcedValues<Double>
        var frameRates: [FrameRateSpec]
        /// Stops of the maker's ND set; optional, may be empty. Not used by the math.
        var ndSetStops: SourcedValues<Int>?
    }
}

/// A list of values with the source they were taken from.
struct SourcedValues<Value: Codable & Equatable>: Codable, Equatable {
    var values: [Value]
    var source: ProfileSource
}

/// A single value with the source it was taken from.
struct SourcedValue<Value: Codable & Equatable>: Codable, Equatable {
    var value: Value
    var source: ProfileSource
}

struct ColorProfileSpec: Codable, Equatable {
    /// Stable within a profile; matches the stored `Prefs.profile` values.
    var id: String
    var name: String
    var kind: ColorProfileKind
    var isoMin: Double
    var isoMax: Double
    var source: ProfileSource
}

struct FrameRateSpec: Codable, Equatable {
    var fps: Double
    /// A faster shutter denominator added in front of the list at this fps.
    var fastestShutter: Double?
    /// Replaces the profile-wide shutter list at this fps.
    var shutters: SourcedValues<Double>?
    /// Caps the color profiles' isoMax at this fps.
    var isoMaxOverride: Double?
    var source: ProfileSource
}

// MARK: - Open enums

/// Enums of the format decode unknown values to `.unknown(raw)` and keep
/// them on re-encode, so files from newer apps stay readable.
protocol OpenStringEnum: Codable, Equatable {
    init(rawString: String)
    var rawString: String { get }
}

extension OpenStringEnum {
    init(from decoder: Decoder) throws {
        self.init(rawString: try decoder.singleValueContainer().decode(String.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawString)
    }
}

enum ProfileSource: OpenStringEnum {
    /// Read on the drone.
    case field
    /// Maker spec.
    case official
    /// Retailer or review.
    case secondary
    case assumed
    /// Edited by the user.
    case user
    case unknown(String)

    init(rawString: String) {
        switch rawString {
        case "field": self = .field
        case "official": self = .official
        case "secondary": self = .secondary
        case "assumed": self = .assumed
        case "user": self = .user
        default: self = .unknown(rawString)
        }
    }

    var rawString: String {
        switch self {
        case .field: "field"
        case .official: "official"
        case .secondary: "secondary"
        case .assumed: "assumed"
        case .user: "user"
        case .unknown(let raw): raw
        }
    }
}

enum ColorProfileKind: OpenStringEnum {
    case standard, hdr, log
    case unknown(String)

    init(rawString: String) {
        switch rawString {
        case "standard": self = .standard
        case "hdr": self = .hdr
        case "log": self = .log
        default: self = .unknown(rawString)
        }
    }

    var rawString: String {
        switch self {
        case .standard: "standard"
        case .hdr: "hdr"
        case .log: "log"
        case .unknown(let raw): raw
        }
    }
}

enum ISOStepSize: OpenStringEnum {
    case full, third
    case unknown(String)

    init(rawString: String) {
        switch rawString {
        case "full": self = .full
        case "third": self = .third
        default: self = .unknown(rawString)
        }
    }

    var rawString: String {
        switch self {
        case .full: "full"
        case .third: "third"
        case .unknown(let raw): raw
        }
    }

    /// Steps per stop; unknown values count as full stops.
    var stepsPerStop: Int { self == .third ? 3 : 1 }
}

// MARK: - Errors

enum DroneProfileError: Error, Equatable, CustomStringConvertible {
    case fileNotFound(id: String)
    /// The file is newer than this app ("update the app").
    case newerSchemaVersion(Int)
    case unsupportedSchemaVersion(Int)
    /// Not valid JSON or not the v1 shape; the message is for logs only.
    case malformed(String)
    case emptyApertures
    case emptyColorProfiles
    case emptyFrameRates
    case emptyShutters
    /// A number that must be finite and positive is not; `field` names it.
    case nonPositiveNumber(field: String)
    case duplicateFrameRate(Double)
    case duplicateColorProfileID(String)
    case shuttersNotDescending(fps: Double?)
    case isoMinAboveMax(colorProfileID: String)
    case noISOStepInRange(colorProfileID: String)
    /// A frame rate's `isoMaxOverride` leaves a color profile without an ISO step.
    case noISOStepAtFrameRate(fps: Double, colorProfileID: String)
    case noShutterAtFrameRate(Double)
    /// A number outside the plausible range of its field.
    case outOfRange(field: String)
    /// A list longer than the format allows.
    case tooManyEntries(field: String)
    /// A profile name (nil) or color-profile name that is empty or too long, has
    /// outer white space or a line break.
    case invalidName(colorProfileID: String?)

    var description: String {
        switch self {
        case .fileNotFound(let id): "Profile file not found: \(id)"
        case .newerSchemaVersion(let v): "Profile schema version \(v) is newer than supported"
        case .unsupportedSchemaVersion(let v): "Unsupported profile schema version \(v)"
        case .malformed(let message): "Malformed profile: \(message)"
        case .emptyApertures: "No aperture values"
        case .emptyColorProfiles: "No color profiles"
        case .emptyFrameRates: "No frame rates"
        case .emptyShutters: "No shutter values"
        case .nonPositiveNumber(let field): "Not a finite positive number: \(field)"
        case .duplicateFrameRate(let fps): "Duplicate frame rate \(fps)"
        case .duplicateColorProfileID(let id): "Duplicate color profile id \(id)"
        case .shuttersNotDescending(let fps):
            "Shutter list not strictly descending" + (fps.map { " at \($0) fps" } ?? "")
        case .isoMinAboveMax(let id): "isoMin above isoMax in color profile \(id)"
        case .noISOStepInRange(let id): "No full-stop ISO between isoMin and isoMax in color profile \(id)"
        case .noShutterAtFrameRate(let fps): "No shutter speed at \(fps) fps"
        case .outOfRange(let field): "Value out of range: \(field)"
        case .tooManyEntries(let field): "Too many entries: \(field)"
        case .invalidName(let id): "Invalid name" + (id.map { " of color profile \($0)" } ?? "")
        case .noISOStepAtFrameRate(let fps, let id):
            "isoMaxOverride at \(fps) fps leaves no ISO step in color profile \(id)"
        }
    }
}

// MARK: - Decoding and loading

extension DroneProfile {
    private struct Header: Decodable { let schemaVersion: Int }

    /// Decodes and validates a profile file. Throws `DroneProfileError` only.
    static func decode(from data: Data) throws -> DroneProfile {
        // Version first: a newer file may not fit the v1 types at all.
        let version: Int
        do {
            version = try JSONDecoder().decode(Header.self, from: data).schemaVersion
        } catch {
            throw DroneProfileError.malformed(String(describing: error))
        }
        if version > currentSchemaVersion { throw DroneProfileError.newerSchemaVersion(version) }
        // Lower versions would be migrated here; none exist.
        if version < 1 { throw DroneProfileError.unsupportedSchemaVersion(version) }

        let profile: DroneProfile
        do {
            profile = try JSONDecoder().decode(DroneProfile.self, from: data)
        } catch {
            throw DroneProfileError.malformed(String(describing: error))
        }
        try profile.validate()
        return profile
    }

    /// Encodes the profile as JSON (the export shape).
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Loads a bundled profile `<id>.json`. Xcode's synchronized folder groups
    /// copy `Luxbrake/Profiles/*.json` flat into the bundle root, so no
    /// subdirectory is used.
    static func loadBundled(id: String, bundle: Bundle = .main) throws -> DroneProfile {
        guard let url = bundle.url(forResource: id, withExtension: "json") else {
            throw DroneProfileError.fileNotFound(id: id)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DroneProfileError.malformed(String(describing: error))
        }
        return try decode(from: data)
    }

    /// The built-in Mini 5 Pro profile. An invalid bundled file asserts in debug;
    /// in release the compiled-in values are used instead, without a crash.
    static let miniFivePro: DroneProfile = {
        do {
            return try loadBundled(id: miniFiveProFallback.id)
        } catch {
            assertionFailure("Built-in profile invalid: \(error)")
            return miniFiveProFallback
        }
    }()

    /// Ids of the built-in profiles in picker order. Compiled in, because the JSON
    /// files sit flat in the bundle root. Ids are final: a shipped id is never
    /// renamed or removed.
    static let builtInIDs = [
        "dji-mini-5-pro", "dji-mini-4-pro", "dji-mini-3-pro", "dji-mini-3",
        "dji-air-3s", "dji-air-3",
        "dji-mavic-4-pro", "dji-mavic-3-pro", "dji-mavic-3-classic",
        "dji-flip",
    ]

    /// The built-in profiles in picker order, loaded once. An invalid file asserts
    /// in debug and is left out in release; the Mini 5 Pro has its own fallback.
    static let builtIn: [DroneProfile] = builtInIDs.compactMap { id in
        if id == miniFiveProFallback.id { return miniFivePro }
        do {
            return try loadBundled(id: id)
        } catch {
            assertionFailure("Built-in profile \(id) invalid: \(error)")
            return nil
        }
    }

    /// The drone used until the user picks one.
    static let defaultID = miniFiveProFallback.id

    /// The built-in or own profile with the stored id, or the Mini 5 Pro. The id is
    /// only compared, never used as a file name. Views ask `ProfileStore.selected(id:)`,
    /// which passes the own profiles.
    static func selected(id stored: String, own: [DroneProfile]) -> DroneProfile {
        (builtIn + own).first { $0.id == stored } ?? miniFivePro
    }

    /// Whether the user made this profile.
    var isOwn: Bool { !Self.builtInIDs.contains(id) }

    /// The name without the maker, for tight spots ("Mavic 3 Classic").
    var shortName: String {
        name.hasPrefix("DJI ") ? String(name.dropFirst(4)) : name
    }

    /// Frozen copy of `Profiles/dji-mini-5-pro.json` (a test keeps both equal).
    static let miniFiveProFallback = DroneProfile(
        schemaVersion: 1,
        id: "dji-mini-5-pro",
        name: "DJI Mini 5 Pro",
        basedOn: nil,
        video: Video(
            aperture: SourcedValues(values: [1.8], source: .official),
            isoManualSteps: SourcedValue(value: .full, source: .field),
            colorProfiles: [
                ColorProfileSpec(id: "normal", name: "Normal", kind: .standard,
                                 isoMin: 100, isoMax: 12800, source: .official),
                ColorProfileSpec(id: "hlg", name: "HLG", kind: .hdr,
                                 isoMin: 100, isoMax: 3200, source: .official),
                ColorProfileSpec(id: "dlogm", name: "D-Log M", kind: .log,
                                 isoMin: 100, isoMax: 3200, source: .official),
            ],
            shutters: SourcedValues(values: [
                8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640,
                500, 400, 320, 240, 200, 160, 120, 100, 80, 60, 50, 40, 30, 25,
            ], source: .field),
            frameRates: [
                FrameRateSpec(fps: 24, source: .official),
                FrameRateSpec(fps: 25, source: .field),
                FrameRateSpec(fps: 30, source: .official),
                FrameRateSpec(fps: 48, source: .official),
                FrameRateSpec(fps: 50, source: .official),
                FrameRateSpec(fps: 60, fastestShutter: 16000, source: .field),
                FrameRateSpec(fps: 120, fastestShutter: 16000, shutters: nil,
                              isoMaxOverride: 6400, source: .assumed),
            ],
            ndSetStops: SourcedValues(values: [3, 5, 7], source: .official)
        )
    )
}

extension FrameRateSpec {
    init(fps: Double, fastestShutter: Double? = nil, source: ProfileSource) {
        self.init(fps: fps, fastestShutter: fastestShutter, shutters: nil,
                  isoMaxOverride: nil, source: source)
    }
}

// MARK: - Derived values

extension DroneProfile.Video {
    /// Shutter denominators (1/x) selectable at a frame rate, fastest first:
    /// the per-fps override or the profile list, `fastestShutter` in front,
    /// never slower than one frame. Empty for an fps the profile lacks.
    func shutterDenominators(fps: Double) -> [Double] {
        guard let rate = frameRates.first(where: { $0.fps == fps }) else { return [] }
        return shutterDenominators(for: rate)
    }

    func shutterDenominators(for rate: FrameRateSpec) -> [Double] {
        let base = rate.shutters?.values ?? shutters.values
        let all = (rate.fastestShutter.map { [$0] } ?? []) + base
        return all.filter { $0 >= rate.fps - 1e-9 }
    }
}

/// The ISO values a color profile allows at one frame rate. No `ClosedRange`:
/// that traps when an unvalidated profile has its cap below `isoMin`.
struct ISOLimits: Equatable {
    var min: Double
    var max: Double
    /// The frame rate's cap is below the color profile's own maximum.
    var isCapped: Bool
}

extension DroneProfile.Video {
    /// Used by the exposure math and by Settings, so both show the same limits.
    func isoLimits(for color: ColorProfileSpec, at rate: FrameRateSpec) -> ISOLimits {
        let cap = rate.isoMaxOverride ?? .infinity
        return ISOLimits(min: color.isoMin, max: Swift.min(color.isoMax, cap), isCapped: cap < color.isoMax)
    }

    /// "ISO 100–12800", or "ISO 100–3200 (120 fps)" where that frame rate's cap binds.
    func isoLabel(for color: ColorProfileSpec, fps: Double) -> String {
        guard let rate = frameRates.first(where: { $0.fps == fps }) else {
            return "ISO \(Int(color.isoMin))–\(Int(color.isoMax))"
        }
        let limits = isoLimits(for: color, at: rate)
        return "ISO \(Int(limits.min))–\(Int(limits.max))" + (limits.isCapped ? " (\(Int(fps)) fps)" : "")
    }
}

// MARK: - Stored preferences fallback

extension DroneProfile.Video {
    /// The stored fps if the profile offers it, otherwise the nearest offered
    /// one (tie → lower), e.g. a stored 100 becomes 120 on the Mini 5 Pro.
    func resolvedFPS(_ stored: Double) -> Double {
        frameRates.map(\.fps).min {
            (abs($0 - stored), $0) < (abs($1 - stored), $1)
        } ?? stored
    }

    /// The stored color profile, or the first one if the profile lacks it.
    func resolvedColorProfile(id stored: String) -> ColorProfileSpec? {
        colorProfiles.first { $0.id == stored } ?? colorProfiles.first
    }

    /// The stored aperture if offered, otherwise the first value.
    func resolvedAperture(_ stored: Double) -> Double {
        aperture.values.contains(stored) ? stored : (aperture.values.first ?? stored)
    }

    /// The stored shutter denominator, or the nearest one in stops offered at
    /// this frame rate (tie → the faster shutter).
    func resolvedShutter(_ stored: Double, fps: Double) -> Double {
        Self.nearestInStops(to: stored, in: shutterDenominators(fps: fps))  // fastest first
    }

    /// The stored Auto-mode ISO, or the nearest one in stops the drone can show
    /// (tie → the lower ISO).
    func resolvedAutoISO(_ stored: Double) -> Double {
        Self.nearestInStops(to: stored, in: Exposure.autoISOSteps(self))  // ascending
    }

    /// The option nearest to `stored` in stops. On a tie the earlier option wins,
    /// so the order of `options` decides; the margin absorbs rounding in log2.
    static func nearestInStops(to stored: Double, in options: [Double]) -> Double {
        guard stored.isFinite, stored > 0 else { return options.first ?? stored }
        var best: (value: Double, distance: Double)?
        for option in options {
            let distance = abs(log2(option / stored))
            if let current = best, distance >= current.distance - 1e-9 { continue }
            best = (option, distance)
        }
        return best?.value ?? stored
    }
}

// MARK: - Unverified values

extension ProfileSource {
    /// Read on the drone or stated by the maker. Everything else, including
    /// unknown sources, still needs a look at the real drone.
    var isVerified: Bool { self == .field || self == .official }
}

extension DroneProfile.Video {
    /// Groups of values the settings hint can name, in display order.
    enum ValueGroup: CaseIterable {
        case aperture, isoRange, isoSteps, shutters, frameRates
    }

    /// Groups with at least one unverified value.
    var unverifiedGroups: [ValueGroup] {
        ValueGroup.allCases.filter { group in
            let sources: [ProfileSource] = switch group {
            case .aperture: [aperture.source]
            case .isoRange: colorProfiles.map(\.source)
            case .isoSteps: [isoManualSteps.source]
            case .shutters: [shutters.source] + frameRates.compactMap { $0.shutters?.source }
            case .frameRates: frameRates.map(\.source)
            }
            return !sources.allSatisfy(\.isVerified)
        }
    }
}

// MARK: - Validation

extension DroneProfile {
    // Plausibility bounds; imported files will face these, and the UI uses Int(...).
    static let apertureRange = 0.5...64.0
    static let isoRange = 25.0...409_600
    static let fpsRange = 1.0...1000
    static let shutterRange = 1.0...100_000
    static let ndStopsRange = 1...20
    static let maxListEntries = 64
    static let maxFrameRatesOrColorProfiles = 32
    /// Characters of a profile or color-profile name.
    static let nameLength = 1...40

    /// Full-stop ISO values 100·2ⁿ inside `isoRange` (25 … 409600), exact in Double.
    /// Every color profile needs one of these in range, whatever `isoManualSteps`
    /// says, because the user's third-stop toggle wins and may be off. Each full
    /// stop is also a nominal third stop, so this covers third stops too.
    static let fullStopISOs: [Double] = (-2...12).map { 100 * pow(2, Double($0)) }

    /// Whether a full-stop ISO lies in [min, max]. An empty range has none.
    static func hasFullStopISO(min: Double, max: Double) -> Bool {
        fullStopISOs.contains { $0 >= min && $0 <= max }
    }

    /// Checks the rules of the format. Throws `DroneProfileError`, never traps.
    func validate() throws {
        let v = video
        func isValid(name: String) -> Bool {
            Self.nameLength.contains(name.count)
                && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
                && !name.contains(where: \.isNewline)
        }
        func number(_ x: Double, _ field: String, in range: ClosedRange<Double>) throws {
            guard x.isFinite, x > 0 else { throw DroneProfileError.nonPositiveNumber(field: field) }
            guard range.contains(x) else { throw DroneProfileError.outOfRange(field: field) }
        }
        func count(_ n: Int, _ field: String, max: Int = Self.maxListEntries) throws {
            guard n <= max else { throw DroneProfileError.tooManyEntries(field: field) }
        }
        func strictlyDescending(_ xs: [Double]) -> Bool {
            zip(xs, xs.dropFirst()).allSatisfy { $0 > $1 }
        }

        guard isValid(name: name) else { throw DroneProfileError.invalidName(colorProfileID: nil) }
        guard !v.aperture.values.isEmpty else { throw DroneProfileError.emptyApertures }
        guard !v.colorProfiles.isEmpty else { throw DroneProfileError.emptyColorProfiles }
        guard !v.frameRates.isEmpty else { throw DroneProfileError.emptyFrameRates }
        guard !v.shutters.values.isEmpty else { throw DroneProfileError.emptyShutters }

        try count(v.aperture.values.count, "aperture")
        try count(v.shutters.values.count, "shutters")
        try count(v.ndSetStops?.values.count ?? 0, "ndSetStops")
        try count(v.colorProfiles.count, "colorProfiles", max: Self.maxFrameRatesOrColorProfiles)
        try count(v.frameRates.count, "frameRates", max: Self.maxFrameRatesOrColorProfiles)

        for a in v.aperture.values { try number(a, "aperture", in: Self.apertureRange) }
        for s in v.shutters.values { try number(s, "shutters", in: Self.shutterRange) }
        guard strictlyDescending(v.shutters.values) else {
            throw DroneProfileError.shuttersNotDescending(fps: nil)
        }
        for stops in v.ndSetStops?.values ?? [] {
            guard stops > 0 else { throw DroneProfileError.nonPositiveNumber(field: "ndSetStops") }
            guard Self.ndStopsRange.contains(stops) else {
                throw DroneProfileError.outOfRange(field: "ndSetStops")
            }
        }

        var ids = Set<String>()
        for cp in v.colorProfiles {
            try number(cp.isoMin, "isoMin", in: Self.isoRange)
            try number(cp.isoMax, "isoMax", in: Self.isoRange)
            guard ids.insert(cp.id).inserted else {
                throw DroneProfileError.duplicateColorProfileID(cp.id)
            }
            guard isValid(name: cp.name) else {
                throw DroneProfileError.invalidName(colorProfileID: cp.id)
            }
            guard cp.isoMin <= cp.isoMax else {
                throw DroneProfileError.isoMinAboveMax(colorProfileID: cp.id)
            }
            guard Self.hasFullStopISO(min: cp.isoMin, max: cp.isoMax) else {
                throw DroneProfileError.noISOStepInRange(colorProfileID: cp.id)
            }
        }

        var seenFPS = Set<Double>()
        for rate in v.frameRates {
            try number(rate.fps, "fps", in: Self.fpsRange)
            guard seenFPS.insert(rate.fps).inserted else {
                throw DroneProfileError.duplicateFrameRate(rate.fps)
            }
            if let cap = rate.isoMaxOverride {
                try number(cap, "isoMaxOverride", in: Self.isoRange)
                // The cap must leave every color profile a full-stop ISO at this fps;
                // a cap below isoMin leaves an empty range.
                for cp in v.colorProfiles
                where !Self.hasFullStopISO(min: cp.isoMin, max: Swift.min(cp.isoMax, cap)) {
                    throw DroneProfileError.noISOStepAtFrameRate(fps: rate.fps, colorProfileID: cp.id)
                }
            }
            if let override = rate.shutters {
                guard !override.values.isEmpty else { throw DroneProfileError.emptyShutters }
                try count(override.values.count, "shutters")
                for s in override.values { try number(s, "shutters", in: Self.shutterRange) }
                guard strictlyDescending(override.values) else {
                    throw DroneProfileError.shuttersNotDescending(fps: rate.fps)
                }
            }
            if let fastest = rate.fastestShutter {
                try number(fastest, "fastestShutter", in: Self.shutterRange)
                let head = (rate.shutters ?? v.shutters).values.first ?? 0
                guard fastest > head else {
                    throw DroneProfileError.shuttersNotDescending(fps: rate.fps)
                }
            }
            guard !v.shutterDenominators(for: rate).isEmpty else {
                throw DroneProfileError.noShutterAtFrameRate(rate.fps)
            }
        }
    }
}
