import SwiftUI

struct SettingsView: View {
    @Environment(ProfileStore.self) private var profiles
    @AppStorage(Prefs.drone) private var droneID = DroneProfile.defaultID
    @AppStorage(Prefs.fps) private var fps: Double = 25
    @AppStorage(Prefs.profile) private var profileRaw = "normal"
    @AppStorage(Prefs.aperture) private var storedAperture: Double = 0
    @AppStorage(Prefs.calibration) private var calibration: Double = 0
    @AppStorage(Prefs.sunMode) private var sunMode = false
    @AppStorage(Prefs.isoThirdStops) private var isoThirdStops = false
    @State private var editing: ProfileEditor.Request?

    private var drone: DroneProfile { profiles.selected(id: droneID) }
    /// Stored choices, mapped onto what the profile offers.
    private var fpsSelection: Binding<Double> {
        Binding(get: { drone.video.resolvedFPS(fps) }, set: { fps = $0 })
    }
    private var colorSelection: Binding<String> {
        Binding(get: { drone.video.resolvedColorProfile(id: profileRaw)?.id ?? profileRaw },
                set: { profileRaw = $0 })
    }
    private var droneSelection: Binding<String> {
        Binding(get: { drone.id }, set: { droneID = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                droneSection

                Section {
                    Picker("Frame rate", selection: fpsSelection) {
                        ForEach(drone.video.frameRates.map(\.fps), id: \.self) { Text(verbatim: "\(Int($0)) fps").tag($0) }
                    }
                    Picker("Color profile", selection: colorSelection) {
                        ForEach(drone.video.colorProfiles, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
                    }
                    Toggle("ISO in 1/3 stops", isOn: $isoThirdStops)
                } header: {
                    Text("Recording")
                } footer: {
                    Text(drone.isOwn
                        ? "Off: the app only suggests ISO 100, 200, 400 … and makes up the rest with the shutter. Turn on if your flight app also offers values like ISO 125 or 160 in manual mode."
                        : "Off: the app only suggests ISO 100, 200, 400 … and makes up the rest with the shutter. Turn on if DJI Fly also offers values like ISO 125 or 160 in manual mode.")
                }

                Section {
                    // Above the toggle, because the footer is about the sun mode.
                    if UIApplication.shared.supportsAlternateIcons { AppIconRow() }
                    Toggle("Sun mode", isOn: $sunMode)
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Bright, high-contrast look for full sun. You can also switch it with the sun icon in the “Meter” tab.")
                }

                Section {
                    Stepper(value: $calibration, in: -3...3, step: 0.1) {
                        LabeledContent("Correction", value: String(localized: "\(calibration, format: .signedOneDecimal) EV"))
                    }
                    if calibration != 0 {
                        Button("Reset") { calibration = 0 }
                    }
                } header: {
                    Text("Calibrate iPhone metering")
                } footer: {
                    Text(drone.isOwn
                        ? "Easiest way: measure the scene with the iPhone, then in the “Meter” tab under “Drone”, enter the values from your flight app and tap “Match iPhone”. Here you can fine-tune the value by hand."
                        : "Easiest way: measure the scene with the iPhone, then in the “Meter” tab under “Drone”, enter the values from DJI Fly and tap “Match iPhone”. Here you can fine-tune the value by hand.")
                }

                Section {
                    NavigationLink("Export and backup") { BackupView() }
                }

                Section {
                    NavigationLink("About") { AboutView() }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Settings")
            .sheet(item: $editing) { ProfileEditor(request: $0) }
        }
    }

    private var droneSection: some View {
        Section {
            Picker("Model", selection: droneSelection) {
                ForEach(DroneProfile.builtIn, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
                if !profiles.own.isEmpty {
                    Section("My drones") {
                        ForEach(profiles.own, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
                    }
                }
            }
            if drone.video.aperture.values.count > 1 {
                AperturePicker(video: drone.video, stored: $storedAperture)
            } else {
                LabeledContent("Aperture", value: String(localized: "f/\(drone.video.resolvedAperture(storedAperture), format: .number.precision(.fractionLength(1...2))) (fixed)"))
            }
            ForEach(drone.video.colorProfiles, id: \.id) { color in
                LabeledContent {
                    Text(verbatim: drone.video.isoLabel(for: color, fps: drone.video.resolvedFPS(fps)))
                } label: {
                    Text(verbatim: color.name)
                }
            }
            if drone.isOwn {
                Button("Edit") { editing = .init(draft: ProfileDraft(drone), isNew: false) }
            }
            Button("Copy and adjust") {
                let copy = profiles.copy(of: drone, name: profiles.copyName(for: drone.name))
                editing = .init(draft: ProfileDraft(copy), isNew: true)
            }
            unreadableFiles
        } header: {
            Text("Drone")
        } footer: {
            if let hint = drone.ownProfileHint ?? unverifiedHint { Text(hint) }
        }
    }

    /// Files that were skipped; they stay on the device.
    @ViewBuilder
    private var unreadableFiles: some View {
        let newer = profiles.newerFileCount, damaged = profiles.damagedFileCount
        Group {
            if newer == 1 {
                Text("1 profile needs a newer version of the app.")
            } else if newer > 1 {
                Text("\(newer) profiles need a newer version of the app.")
            }
            if damaged == 1 {
                Text("1 profile could not be read.")
            } else if damaged > 1 {
                Text("\(damaged) profiles could not be read.")
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.dim)
    }

    /// Names the values nobody has read off this drone; nil when all are verified.
    private var unverifiedHint: String? {
        let groups = drone.video.unverifiedGroups.map(label)
        guard !groups.isEmpty else { return nil }
        return String(localized: "Not verified yet: \(groups.formatted(.list(type: .and))). Compare them with DJI Fly.")
    }

    private func label(_ group: DroneProfile.Video.ValueGroup) -> String {
        switch group {
        case .aperture: String(localized: "aperture")
        case .isoRange: String(localized: "ISO range")
        case .isoSteps: String(localized: "ISO steps")
        case .shutters: String(localized: "shutter speeds")
        case .frameRates: String(localized: "frame rates")
        }
    }
}
