import SwiftUI

/// Picker for a variable aperture. The user sets it like the frame rate; the app
/// never recommends one. Meter tab and Settings share it and the stored value.
struct AperturePicker: View {
    let video: DroneProfile.Video
    @Binding var stored: Double

    var body: some View {
        Picker("Aperture", selection: Binding(get: { video.resolvedAperture(stored) }, set: { stored = $0 })) {
            ForEach(video.aperture.values, id: \.self) { Text(verbatim: Self.label($0)).tag($0) }
        }
    }

    /// "f/5.6", "f/8"; the decimal separator follows the locale.
    static func label(_ aperture: Double) -> String {
        "f/\(aperture.formatted(.number.precision(.fractionLength(0...2))))"
    }
}
