import AVFoundation
import SwiftData
import SwiftUI

struct MeterView: View {
    enum Source: String, CaseIterable, Identifiable {
        // Raw values are stored in AppStorage; keep them unchanged.
        case phone = "iPhone", drone = "Drohne", scene = "Szene"
        var id: String { rawValue }

        var label: String {
            switch self {
            case .phone: "iPhone"
            case .drone: String(localized: "Drone")
            case .scene: String(localized: "Scene")
            }
        }
    }

    @Query(sort: \NDFilter.stops) private var filters: [NDFilter]
    @Environment(ProfileStore.self) private var profiles
    @Environment(LaunchIntro.self) private var intro
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The scene symbols grow with the text and are wider than their frame, so the gap grows too.
    @ScaledMetric(relativeTo: .subheadline) private var sceneIconWidth: CGFloat = 22
    @ScaledMetric(relativeTo: .subheadline) private var sceneIconSpacing: CGFloat = 8
    @AppStorage(Prefs.drone) private var droneID = DroneProfile.defaultID
    @AppStorage(Prefs.fps) private var fps: Double = 25
    @AppStorage(Prefs.profile) private var profileRaw = "normal"
    @AppStorage(Prefs.aperture) private var storedAperture: Double = 0
    @AppStorage(Prefs.calibration) private var calibration: Double = 0
    @AppStorage(Prefs.sunMode) private var sunMode = false
    @AppStorage(Prefs.isoThirdStops) private var isoThirdStops = false

    // Inputs survive app restarts.
    @AppStorage(Prefs.source) private var source: Source = .phone
    @AppStorage(Prefs.droneShutter) private var storedDroneShutter: Double = 1000
    @AppStorage(Prefs.droneISO) private var storedDroneISO: Double = 100
    @AppStorage(Prefs.droneFilter) private var droneFilterStops = 0
    @AppStorage(Prefs.scene) private var scene: ScenePreset = .sunny

    @State private var meter = LightMeter()
    /// Frozen iPhone reading, without calibration.
    @State private var heldRawEV: Double?
    @State private var spot: CGPoint?
    @State private var calibrationNote: String?

    private var drone: DroneProfile { profiles.selected(id: droneID) }
    /// Stored choices, mapped onto what the profile offers (see `resolvedFPS`).
    /// Only a picker writes them, so switching the drone back restores them.
    private var currentFPS: Double { drone.video.resolvedFPS(fps) }
    private var colorProfile: ColorProfileSpec? { drone.video.resolvedColorProfile(id: profileRaw) }
    private var aperture: Double { drone.video.resolvedAperture(storedAperture) }
    private var hasVariableAperture: Bool { drone.video.aperture.values.count > 1 }
    private var droneShutterDen: Double { drone.video.resolvedShutter(storedDroneShutter, fps: currentFPS) }
    private var droneISO: Double { drone.video.resolvedAutoISO(storedDroneISO) }
    private var fpsSelection: Binding<Double> { Binding(get: { currentFPS }, set: { fps = $0 }) }
    private var colorSelection: Binding<String> {
        Binding(get: { colorProfile?.id ?? profileRaw }, set: { profileRaw = $0 })
    }
    private var shutterSelection: Binding<Double> {
        Binding(get: { droneShutterDen }, set: { storedDroneShutter = $0 })
    }
    private var isoSelection: Binding<Double> {
        Binding(get: { droneISO }, set: { storedDroneISO = $0 })
    }

    /// Live or held iPhone reading without calibration.
    private var phoneRawEV: Double? { heldRawEV ?? meter.stableEV }
    /// The same, or the last one before leaving the iPhone tab, to compare with the drone.
    private var lastPhoneRawEV: Double? { phoneRawEV ?? meter.lastEV }

    private var droneEV: Double {
        Exposure.ev100(aperture: aperture, shutter: 1 / droneShutterDen, iso: droneISO)
            + Double(droneFilterStops)
    }

    private var ev: Double? {
        switch source {
        case .phone: phoneRawEV.map { $0 + calibration }
        case .drone: droneEV
        case .scene: scene.ev
        }
    }

    /// Extra info per owned strength, e.g. "ND32/PL · Freewell".
    private var ownedDetail: [Int: String] {
        Dictionary(grouping: filters, by: \.stops).compactMapValues { group in
            let parts = Set(group.map { $0.brand.isEmpty ? $0.label : "\($0.label) · \($0.brand)" }).sorted()
            if parts == [Exposure.ndLabel(stops: group[0].stops)] { return nil }
            return parts.joined(separator: "  /  ")
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Picker("Source", selection: $source) {
                        ForEach(Source.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch source {
                    case .phone: phoneInput
                    case .drone: droneInput
                    case .scene: sceneInput
                    }

                    evHeader

                    if let ev {
                        if let recommendation = Exposure.recommend(
                            ev: ev, ownedStops: filters.map(\.stops), fps: currentFPS, profile: drone,
                            colorProfileID: colorProfile?.id ?? profileRaw, aperture: aperture,
                            thirdStopISO: isoThirdStops
                        ) {
                            ResultView(
                                recommendation: recommendation,
                                kelvin: source == .scene ? scene.kelvin : nil,
                                ownedDetail: ownedDetail
                            )
                        } else {
                            Card { Text("No settings possible for this profile.") }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .background(Theme.bg)
            .navigationTitle("Luxbrake")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { sunMode.toggle() } label: {
                        Image(systemName: sunMode ? "sun.max.fill" : "sun.max")
                    }
                    .accessibilityLabel("Sun mode")
                }
                shootingMenu
            }
        }
        .task(id: meterTask) {
            calibrationNote = nil
            switch meterTask.action {
            case .start: await meter.start()
            case .stop: meter.stop()
            case .wait: break
            }
        }
        .onDisappear { meter.stop() }
    }

    private var meterTask: MeterTask {
        MeterTask(source: source, mayAsk: intro.mayAskForCamera,
                  access: AVCaptureDevice.authorizationStatus(for: .video))
    }

    // MARK: Inputs

    private var phoneInput: some View {
        VStack(alignment: .leading, spacing: 8) {
            cameraPicture
            // Very large text would cover the picture and the button.
            if meter.state == .running, typeSize.isAccessibilitySize {
                Text("Point at the scene · tap = spot metering")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.dim)
            }
        }
    }

    private var cameraPicture: some View {
        ZStack {
            switch meter.state {
            case .running, .idle:
                CameraPreview(session: meter.session) { devicePoint, viewPoint in
                    meter.setMeteringPoint(devicePoint)
                    spot = viewPoint
                    heldRawEV = nil
                }
                reticle
            case .denied:
                placeholder(String(localized: "No camera access. Allow it in iOS Settings."), symbol: "lock.fill")
            case .unavailable(let message):
                placeholder(message, symbol: "video.slash.fill")
            }
        }
        .frame(height: 150)
        .overlay(alignment: .bottomLeading) {
            if meter.state == .running, !typeSize.isAccessibilitySize {
                Text("Point at the scene · tap = spot metering")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(8)
            }
        }
        .overlay(alignment: .topTrailing) {
            if meter.state == .running {
                Button {
                    heldRawEV = heldRawEV == nil ? meter.stableEV : nil
                } label: {
                    Label(heldRawEV == nil ? String(localized: "Hold") : String(localized: "Release"),
                          systemImage: heldRawEV == nil ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(heldRawEV == nil ? .white : Theme.onGood)
                }
                .buttonStyle(.borderedProminent)
                .tint(heldRawEV == nil ? Color.black.opacity(0.6) : Theme.good)
                .disabled(heldRawEV == nil && meter.stableEV == nil)
                .padding(8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke))
    }

    private var reticle: some View {
        GeometryReader { geo in
            let p = spot ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            Circle()
                .strokeBorder(heldRawEV == nil ? Color(red: 1, green: 0.69, blue: 0.13) : .green, lineWidth: 2)
                .frame(width: 48, height: 48)
                // The logo of the start sequence lands here.
                .onGeometryChange(for: CGPoint.self) {
                    let box = $0.frame(in: .global)
                    return CGPoint(x: box.midX, y: box.midY)
                } action: { intro.ring = $0 }
                .onDisappear { intro.ring = nil }
                .position(p)
        }
        .allowsHitTesting(false)
    }

    private func placeholder(_ text: String, symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.title)
            Text(text).font(.footnote).multilineTextAlignment(.center)
        }
        .foregroundStyle(Theme.dim)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.card)
    }

    private var droneInput: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                step("1.circle", "Hover, camera on the subject")
                step("2.circle", "Set ISO and shutter to Auto")
                step("3.circle", "Enter the values from your flight app")
            }
            .font(.subheadline)
            Divider().overlay(Theme.stroke)
            droneRow("Shutter") {
                Picker("Shutter", selection: shutterSelection) {
                    ForEach(drone.video.shutterDenominators(fps: currentFPS), id: \.self) { Text(verbatim: "1/\(Int($0))").tag($0) }
                }
            }
            droneRow("ISO") {
                Picker("ISO", selection: isoSelection) {
                    ForEach(Exposure.autoISOSteps(drone.video), id: \.self) { Text(verbatim: "\(Int($0))").tag($0) }
                }
            }
            if hasVariableAperture {
                droneRow("Aperture") {
                    AperturePicker(video: drone.video, stored: $storedAperture)
                }
            }
            droneRow("Filter mounted") {
                Picker("Filter", selection: $droneFilterStops) {
                    ForEach([0] + Exposure.inventoryStops, id: \.self) { Text(Exposure.ndLabel(stops: $0)).tag($0) }
                }
            }
            Divider().overlay(Theme.stroke)
            calibrateRow
        }
    }

    private func step(_ symbol: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            // Very large text needs the full width; the order stays clear without the number.
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
            Text(text)
        }
    }

    /// Label and value side by side; the value goes below at accessibility text sizes,
    /// where it would break within a number.
    @ViewBuilder
    private func droneRow(_ title: LocalizedStringKey, @ViewBuilder picker: () -> some View) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                picker().labelsHidden().lineLimit(1)
            }
        } else {
            LabeledContent(title, content: picker)
        }
    }

    /// One-tap calibration of the iPhone meter against the drone values.
    @ViewBuilder
    private var calibrateRow: some View {
        if let raw = lastPhoneRawEV {
            let diff = droneEV - raw
            // Side by side, very large text would break the button within a word.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Last iPhone reading: EV \(raw, format: .oneDecimal)"))
                        .font(.footnote.weight(.medium))
                    Text(calibrationNote ?? String(localized: "Difference from drone: \(diff, format: .signedOneDecimal) EV"))
                        .font(.footnote)
                        .foregroundStyle(calibrationNote == nil ? Theme.dim : (abs(diff) > 3 ? Theme.warn : Theme.good))
                }
                if !typeSize.isAccessibilitySize { Spacer() }
                Button("Match iPhone") {
                    if abs(diff) > 3 {
                        calibrationNote = String(localized: "More than 3 EV off – did you measure the same scene?")
                    } else {
                        calibration = (diff * 10).rounded() / 10
                        calibrationNote = String(localized: "Correction \(calibration, format: .signedOneDecimal) EV saved")
                    }
                }
                .buttonStyle(.bordered)
                .font(.footnote.weight(.semibold))
            }
        } else {
            Label("To match, first measure the same scene with the iPhone.", systemImage: "arrow.left.arrow.right")
                .font(.footnote)
                .foregroundStyle(Theme.dim)
        }
    }

    private var sceneInput: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 1 : 2),
                  spacing: 8) {
            ForEach(ScenePreset.allCases) { preset in
                Button { scene = preset } label: {
                    HStack(spacing: sceneIconSpacing) {
                        Image(systemName: preset.symbol).frame(width: sceneIconWidth)
                        Text(preset.label).font(.subheadline).lineLimit(2).minimumScaleFactor(0.7)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 9)
                    .frame(maxHeight: .infinity) // as high as its neighbour with two lines
                    .background(
                        scene == preset ? Theme.accent.opacity(0.2) : Theme.chip,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .foregroundStyle(scene == preset ? Theme.accent : .primary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Header

    private var evHeader: some View {
        EVHeader(ev: ev, isHeld: source == .phone && heldRawEV != nil,
                 droneName: drone.shortName, cameraSummary: cameraSummary)
    }

    /// "120 fps · D-Log M", with the aperture when the user can change it.
    private var cameraSummary: String { shootingValues.joined(separator: " · ") }

    /// The current choices of the shooting menu.
    private var shootingValues: [String] {
        var parts = ["\(Int(currentFPS)) fps", colorProfile?.name ?? ""]
        if hasVariableAperture { parts.append(AperturePicker.label(aperture)) }
        return parts
    }

    private var shootingMenu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if hasVariableAperture {
                    // Submenus: flat, the three lists would not fit on the screen.
                    submenu("Aperture", value: AperturePicker.label(aperture)) {
                        AperturePicker(video: drone.video, stored: $storedAperture)
                    }
                    submenu("Frame rate", value: "\(Int(currentFPS)) fps") { fpsPicker }
                    submenu("Color profile", value: colorProfile?.name ?? "") { colorPicker }
                } else {
                    fpsPicker
                    colorPicker
                }
            } label: {
                Image(systemName: "film")
            }
            .accessibilityLabel("Shooting settings")
            .accessibilityValue(Text(verbatim: shootingValues.joined(separator: ", ")))
        }
    }

    private var fpsPicker: some View {
        Picker("Frame rate", selection: fpsSelection) {
            ForEach(drone.video.frameRates.map(\.fps), id: \.self) { Text(verbatim: "\(Int($0)) fps").tag($0) }
        }
    }

    private var colorPicker: some View {
        Picker("Color profile", selection: colorSelection) {
            ForEach(drone.video.colorProfiles, id: \.id) { Text(verbatim: $0.name).tag($0.id) }
        }
    }

    /// A menu row that shows the current value below its title.
    private func submenu(_ title: LocalizedStringKey, value: String,
                         @ViewBuilder picker: () -> some View) -> some View {
        Menu {
            picker().pickerStyle(.inline).labelsHidden()
        } label: {
            Text(title)
            Text(verbatim: value)
        }
    }
}

/// What the camera does for a source. A new value makes the view act once, so an allowed
/// camera must not see a change when the start sequence ends.
struct MeterTask: Equatable {
    enum Action { case start, stop, wait }

    let source: MeterView.Source
    let action: Action

    /// - Parameters:
    ///   - mayAsk: the system question about the camera may appear.
    ///   - access: only read while it matters.
    init(source: MeterView.Source, mayAsk: Bool, access: @autoclosure () -> AVAuthorizationStatus) {
        self.source = source
        action = source != .phone ? .stop : !mayAsk && access() == .notDetermined ? .wait : .start
    }
}

#Preview {
    MeterView()
        .modelContainer(for: NDFilter.self, inMemory: true)
        .environment(ProfileStore(directory: .temporaryDirectory.appending(path: "PreviewProfiles")))
        .environment(LaunchIntro())
}
