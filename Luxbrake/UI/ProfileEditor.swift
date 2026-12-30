import SwiftUI

/// The form for an own drone profile. All rules are in `ProfileDraft` and
/// `ProfileStore`; nothing is stored before "Save".
struct ProfileEditor: View {
    struct Request: Identifiable {
        let draft: ProfileDraft
        /// A copy that is not stored yet; saving it also selects it.
        let isNew: Bool
        var id: String { draft.original.id }
    }

    @Environment(ProfileStore.self) private var profiles
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ProfileDraft
    @State private var apertureText: String
    @State private var asksDiscard = false
    @State private var asksDelete = false
    @State private var failure: String?
    /// Chip width; grows with the text size.
    @ScaledMetric private var chipWidth: CGFloat = 88
    private let isNew: Bool

    init(request: Request) {
        isNew = request.isNew
        _draft = State(initialValue: request.draft)
        _apertureText = State(initialValue: Self.text(request.draft.apertureEnds.from))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                        .accessibilityLabel("Name")
                    problemText(at: .name)
                } header: {
                    Text("Name")
                }
                apertureSection
                ForEach($draft.colorProfiles, id: \.id) { $color in
                    colorSection($color)
                }
                frameRateSection
                shutterSection
                if !isNew {
                    Section {
                        Button("Delete profile", role: .destructive) { asksDelete = true }
                            .confirmationDialog("Delete this profile?", isPresented: $asksDelete,
                                                titleVisibility: .visible) {
                                Button("Delete profile", role: .destructive, action: delete)
                                Button("Cancel", role: .cancel) {}
                            }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .background(Theme.bg)
            .navigationTitle(isNew ? "New profile" : "Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if draft.hasChanges { asksDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard changes?", isPresented: $asksDiscard,
                                        titleVisibility: .visible) {
                        Button("Discard", role: .destructive) { dismiss() }
                        Button("Keep editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(draft.problem != nil)
                }
            }
            .alert(Text(verbatim: failure ?? ""), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") {}
            }
        }
        .interactiveDismissDisabled(draft.hasChanges)
    }

    // MARK: Sections

    private var apertureSection: some View {
        Section {
            Picker("Aperture", selection: adjustable) {
                Text("Fixed").tag(false)
                Text("Adjustable").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if draft.isApertureAdjustable {
                Picker("From", selection: $draft.apertureEnds.from) { apertureOptions }
                Picker("To", selection: $draft.apertureEnds.to) { apertureOptions }
            } else {
                HStack {
                    Text(verbatim: "f/")
                    TextField("Aperture", text: $apertureText)
                        .keyboardType(.decimalPad)
                        .accessibilityLabel("Aperture")
                        .onChange(of: apertureText) { draft.setFixedAperture(text: apertureText) }
                }
            }
            problemText(at: .aperture)
        } header: {
            Text("Aperture")
        }
    }

    private var apertureOptions: some View {
        ForEach(draft.apertureChoices, id: \.self) { Text(verbatim: AperturePicker.label($0)).tag($0) }
    }

    /// Switching to "Fixed" starts with the opened value in the number field.
    private var adjustable: Binding<Bool> {
        Binding(get: { draft.isApertureAdjustable }, set: { isOn in
            draft.isApertureAdjustable = isOn
            if case .fixed(let value) = draft.aperture { apertureText = Self.text(value) }
        })
    }

    private func colorSection(_ color: Binding<ColorProfileSpec>) -> some View {
        let id = color.wrappedValue.id
        let choices = draft.isoChoices(colorProfileID: id)
        return Section {
            TextField("Name", text: color.name)
                .accessibilityLabel("Name")
            Picker("Lowest ISO", selection: color.isoMin) { isoOptions(choices) }
            Picker("Highest ISO", selection: color.isoMax) { isoOptions(choices) }
            problemText(at: .colorProfile(id: id))
        } header: {
            Text("Color profile")
        }
    }

    private func isoOptions(_ choices: [Double]) -> some View {
        ForEach(choices, id: \.self) { Text(verbatim: "\(Int($0))").tag($0) }
    }

    private var frameRateSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: chipWidth), spacing: 8)], spacing: 8) {
                ForEach(draft.frameRateChoices, id: \.self) { fps in
                    let isOn = draft.frameRates.contains(fps)
                    Button {
                        if isOn { draft.frameRates.remove(fps) } else { draft.frameRates.insert(fps) }
                    } label: {
                        Text(verbatim: "\(Int(fps)) fps")
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(isOn ? Theme.accent.opacity(0.2) : Theme.chip,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(isOn ? Theme.accent : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            problemText(at: .frameRates)
            ForEach(draft.isoCaps, id: \.fps) { cap in
                let limit = Text("At \(String(Int(cap.fps))) fps: ISO up to \(String(Int(cap.iso)))")
                let remove = Button("Remove") { draft.removedISOCaps.insert(cap.fps) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove ISO limit at \(String(Int(cap.fps))) fps")
                // Large text sizes need the button below the text.
                ViewThatFits(in: .horizontal) {
                    HStack { limit; Spacer(); remove }
                    VStack(alignment: .leading) { limit; remove }
                }
                problemText(at: .isoCap(fps: cap.fps))
            }
        } header: {
            Text("Frame rates")
        }
    }

    private var shutterSection: some View {
        Section {
            Picker("Fastest shutter speed", selection: Binding(get: { draft.shownFastestShutter },
                                                               set: { draft.fastestShutter = $0 })) {
                ForEach(draft.fastestShutterChoices, id: \.self) { Text(verbatim: "1/\(Int($0))").tag($0) }
            }
            ForEach(draft.shutterExceptions, id: \.fastest) { exception in
                Text("At \(exception.frameRates.map { String(Int($0)) }.formatted(.list(type: .and))) fps: 1/\(String(Int(exception.fastest)))")
                    .foregroundStyle(Theme.dim)
            }
            problemText(at: .fastestShutter)
        }
    }

    // MARK: Actions

    private func save() {
        do {
            try profiles.save(draft.profile, select: isNew)
            dismiss()
        } catch {
            failure = String(localized: "The profile could not be saved.")
        }
    }

    private func delete() {
        do {
            try profiles.delete(id: draft.original.id)
            dismiss()
        } catch {
            failure = String(localized: "The profile could not be deleted.")
        }
    }

    // MARK: Problems

    /// One sentence below the field that has to change.
    @ViewBuilder
    private func problemText(at field: ProfileDraft.Field) -> some View {
        if let problem = draft.problem, problem.field == field {
            Text(problem.error.editorMessage)
                .font(.footnote)
                .foregroundStyle(Theme.warn)
        }
    }

    /// A number for the text field, in the format of the locale.
    private static func text(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
    }
}

extension DroneProfileError {
    /// What to change in the editor, in plain words.
    var editorMessage: String {
        switch self {
        case .invalidName: String(localized: "Enter a name with 1 to 40 characters.")
        case .nonPositiveNumber(field: "aperture"), .outOfRange(field: "aperture"):
            String(localized: "Enter a number from 0.5 to 64.")
        case .isoMinAboveMax: String(localized: "The lowest ISO is above the highest ISO.")
        case .noISOStepInRange: String(localized: "Choose a range with at least one full stop, such as ISO 100, 200 or 400.")
        case .emptyFrameRates: String(localized: "Choose at least one frame rate.")
        case .noISOStepAtFrameRate:
            String(localized: "A color profile starts above this limit. Remove the limit or choose a lower ISO.")
        case .noShutterAtFrameRate(let fps):
            String(localized: "Too slow for \(String(Int(fps))) fps. Choose a faster shutter speed.")
        default: String(localized: "Choose another value.")
        }
    }
}
