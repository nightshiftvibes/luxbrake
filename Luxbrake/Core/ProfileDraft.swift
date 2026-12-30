import Foundation

/// The editor's working copy: the profile as opened plus the user's choices.
/// `profile` derives the result, so taking a choice back restores the opened
/// values and their sources.
struct ProfileDraft {
    enum Aperture: Equatable {
        case fixed(Double)
        /// Third stops between two values, both included, in either order.
        case range(Double, Double)
    }

    /// The profile as it was when the editor opened; expected to be valid.
    let original: DroneProfile

    var name: String
    /// Nil keeps the opened values.
    var aperture: Aperture?
    /// Only `name`, `isoMin` and `isoMax` are for editing.
    var colorProfiles: [ColorProfileSpec]
    /// The frame rates that are switched on.
    var frameRates: Set<Double>
    /// Nil or the opened list's first value keeps that list and every rate's own
    /// `fastestShutter`.
    var fastestShutter: Double?
    /// Frame rates whose ISO cap the user removed.
    var removedISOCaps: Set<Double> = []

    init(_ profile: DroneProfile) {
        original = profile
        name = profile.name
        colorProfiles = profile.video.colorProfiles
        frameRates = Set(profile.video.frameRates.map(\.fps))
    }

    /// Known shutter denominators, fastest first.
    static let knownShutters: [Double] = [16000] + DroneProfile.miniFiveProFallback.video.shutters.values

    /// Nominal third-stop apertures, widest first.
    static let thirdStopApertures: [Double] = [
        1.4, 1.6, 1.8, 2, 2.2, 2.5, 2.8, 3.2, 3.5, 4, 4.5, 5, 5.6, 6.3, 7.1, 8, 9, 10, 11, 13, 14, 16,
    ]

    /// The edited profile. An entry whose values differ from the opened ones has
    /// the source `user`; a new name alone changes no source.
    var profile: DroneProfile {
        var result = original
        result.name = Self.trimmed(name)
        let old = original.video

        result.video.aperture.values = apertureValues
        if apertureValues != old.aperture.values { result.video.aperture.source = .user }

        result.video.shutters.values = shutterValues
        if shutterValues != old.shutters.values { result.video.shutters.source = .user }

        result.video.colorProfiles = colorProfiles.map { edited in
            var color = edited
            color.name = Self.trimmed(edited.name)
            let before = old.colorProfiles.first { $0.id == edited.id }
            if before?.isoMin != edited.isoMin || before?.isoMax != edited.isoMax { color.source = .user }
            return color
        }

        result.video.frameRates = frameRates.sorted().map { fps in
            guard let before = old.frameRates.first(where: { $0.fps == fps }) else {
                return FrameRateSpec(fps: fps, source: .user)
            }
            var rate = before
            // Also for a rate that was off meanwhile: its old value could be
            // slower than the new list, an error without a visible field.
            if newFastestShutter != nil { rate.fastestShutter = nil }
            if removedISOCaps.contains(fps) { rate.isoMaxOverride = nil }
            if rate != before { rate.source = .user }
            return rate
        }
        return result
    }

    private var apertureValues: [Double] {
        let opened = original.video.aperture.values
        switch aperture {
        case nil: return opened
        case .fixed(let value): return [value]
        case .range(let a, let b):
            // `validate()` rejects these; `min` and `max` could hide a NaN.
            guard a.isFinite, b.isFinite else { return [a, b] }
            let (widest, smallest) = (min(a, b), max(a, b))
            if widest == smallest { return [widest] }
            // The opened ends again: keep that list, it may have other steps.
            if opened.count > 1, opened.min() == widest, opened.max() == smallest { return opened }
            return [widest] + Self.thirdStopApertures.filter { $0 > widest && $0 < smallest } + [smallest]
        }
    }

    /// The chosen fastest shutter, nil when it is the opened one.
    private var newFastestShutter: Double? {
        fastestShutter == original.video.shutters.values.first ? nil : fastestShutter
    }

    /// The opened list, cut at the chosen value or extended with known values.
    private var shutterValues: [Double] {
        let opened = original.video.shutters.values
        guard let fastest = newFastestShutter, let head = opened.first else { return opened }
        let faster = Self.knownShutters.filter { $0 > head && $0 < fastest }
        return [fastest] + faster + opened.filter { $0 < fastest }
    }

    /// Whether anything differs from the opened profile.
    var hasChanges: Bool { profile != original }

    private static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Choices the editor offers

extension ProfileDraft {
    /// Full stops from 100 to 102400 plus the opened limits of this color profile.
    func isoChoices(colorProfileID: String) -> [Double] {
        let opened = original.video.colorProfiles.first { $0.id == colorProfileID }
        let fullStops = Exposure.isoFullStops.filter { (100...102_400).contains($0) }
        return Set(fullStops + [opened?.isoMin, opened?.isoMax].compactMap { $0 }).sorted()
    }

    /// The usual frame rates plus the opened ones.
    var frameRateChoices: [Double] {
        Set([24, 25, 30, 48, 50, 60, 100, 120, 200, 240] + original.video.frameRates.map(\.fps)).sorted()
    }

    /// Known shutters plus the opened fastest one, fastest first.
    var fastestShutterChoices: [Double] {
        Set(Self.knownShutters + original.video.shutters.values.prefix(1)).sorted(by: >)
    }

    /// The fastest shutter to show as chosen.
    var shownFastestShutter: Double {
        fastestShutter ?? original.video.shutters.values.first ?? Self.knownShutters[0]
    }

    struct ShutterException: Equatable {
        var frameRates: [Double]
        var fastest: Double
    }

    /// Switched-on frame rates whose fastest shutter differs from the one shown
    /// as chosen, grouped by value: 1/8000 on the Mini 5 Pro, but 1/16000 at 60
    /// and 120 fps. Choosing a new value ends them; the opened one brings them back.
    var shutterExceptions: [ShutterException] {
        let video = profile.video
        var result: [ShutterException] = []
        for rate in video.frameRates {
            guard let fastest = video.shutterDenominators(for: rate).first,
                  fastest != shownFastestShutter else { continue }
            if let index = result.firstIndex(where: { $0.fastest == fastest }) {
                result[index].frameRates.append(rate.fps)
            } else {
                result.append(ShutterException(frameRates: [rate.fps], fastest: fastest))
            }
        }
        return result
    }

    struct ISOCap: Equatable {
        var fps: Double
        var iso: Double
    }

    /// Switched-on frame rates that still have an ISO cap.
    var isoCaps: [ISOCap] {
        profile.video.frameRates.compactMap { rate in
            rate.isoMaxOverride.map { ISOCap(fps: rate.fps, iso: $0) }
        }
    }

    // MARK: Aperture

    /// Switching starts from the opened values; a fixed one gets the range up to f/11.
    var isApertureAdjustable: Bool {
        get {
            switch aperture {
            case nil: original.video.aperture.values.count > 1
            case .fixed: false
            case .range: true
            }
        }
        set {
            guard newValue != isApertureAdjustable else { return }
            let opened = original.video.aperture.values
            let widest = opened.min() ?? 2.8
            if newValue {
                aperture = .range(widest, opened.count > 1 ? opened.max() ?? widest : max(widest, 11))
            } else {
                aperture = .fixed(widest)
            }
        }
    }

    struct ApertureEnds: Equatable {
        var from: Double
        var to: Double
    }

    /// The ends to show for an adjustable aperture.
    var apertureEnds: ApertureEnds {
        get {
            if case .range(let from, let to) = aperture { return ApertureEnds(from: from, to: to) }
            let opened = original.video.aperture.values
            return ApertureEnds(from: opened.min() ?? 2.8, to: opened.max() ?? 2.8)
        }
        set { aperture = .range(newValue.from, newValue.to) }
    }

    /// Third stops plus the opened ends, widest first.
    var apertureChoices: [Double] {
        let opened = original.video.aperture.values
        return Set(Self.thirdStopApertures + [opened.min(), opened.max()].compactMap { $0 }).sorted()
    }

    /// Takes the text of the number field; anything but a number is an aperture error.
    mutating func setFixedAperture(text: String) {
        aperture = .fixed(Self.number(from: text) ?? .nan)
    }

    /// Reads "1.8" and "1,8", whatever the locale.
    static func number(from text: String) -> Double? {
        let plain = trimmed(text).replacingOccurrences(of: ",", with: ".")
        guard plain.allSatisfy({ $0 == "." || ("0"..."9").contains($0) }) else { return nil }
        return Double(plain)
    }
}

// MARK: - Errors by field

extension ProfileDraft {
    /// The fields of the editor.
    enum Field: Equatable {
        case name, aperture, frameRates, fastestShutter
        /// Nil when the error does not say which one.
        case colorProfile(id: String?)
        /// The line "At 120 fps: ISO up to 3200".
        case isoCap(fps: Double)
    }

    /// The first thing to fix, nil when the profile can be saved.
    var problem: (field: Field?, error: DroneProfileError)? {
        do {
            try profile.validate()
            return nil
        } catch let error as DroneProfileError {
            return (Self.field(for: error), error)
        } catch {
            return (nil, .malformed(""))  // `validate()` throws nothing else
        }
    }

    /// Where the editor shows a validation error. Nil for errors that no edit of
    /// a valid profile can cause.
    static func field(for error: DroneProfileError) -> Field? {
        switch error {
        case .invalidName(let colorProfileID): colorProfileID.map { Field.colorProfile(id: $0) } ?? .name
        case .isoMinAboveMax(let id), .noISOStepInRange(let id): .colorProfile(id: id)
        case .emptyFrameRates: .frameRates
        case .noISOStepAtFrameRate(let fps, _): .isoCap(fps: fps)
        case .noShutterAtFrameRate: .fastestShutter
        case .nonPositiveNumber(let field), .outOfRange(let field), .tooManyEntries(let field):
            switch field {
            case "aperture": .aperture
            case "isoMin", "isoMax": .colorProfile(id: nil)
            case "fps", "frameRates": .frameRates
            case "shutters": .fastestShutter
            default: nil
            }
        case .fileNotFound, .newerSchemaVersion, .unsupportedSchemaVersion, .malformed,
             .emptyApertures, .emptyColorProfiles, .emptyShutters, .duplicateFrameRate,
             .duplicateColorProfileID, .shuttersNotDescending: nil
        }
    }
}
