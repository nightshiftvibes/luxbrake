import SwiftData
import SwiftUI

/// Settings > Export and backup.
struct BackupView: View {
    @Environment(ProfileStore.self) private var profiles
    @Environment(BackupRestorer.self) private var restorer
    @Environment(\.modelContext) private var context
    @State private var isWriting = false
    @State private var isPicking = false
    @State private var shared: SharedFile?
    /// Set once a backup was written; before that only damaged files are known.
    @State private var leftOut: (profiles: Int, filters: Int)?
    @State private var failure: String?

    private struct SharedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        Form {
            Section {
                Button(action: create) {
                    HStack {
                        Text("Create backup")
                        Spacer()
                        if isWriting { ProgressView() }
                    }
                }
                .disabled(isWriting)
                leftOutLines
            } footer: {
                Text("One file, for example for a new iPhone, with your own drone profiles and their names, your filters with their brands and the date each was added, your settings, and the time of the backup. The calibration is not in it, because it belongs to this iPhone.")
            }
            Section {
                Button("Restore backup") { isPicking = true }
                    .disabled(isWriting)
            } footer: {
                Text("Restoring only adds what is missing. Profiles and filters on this iPhone are kept.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle("Export and backup")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $shared) { ShareSheet(url: $0.url).presentationDetents([.medium, .large]) }
        // Any file, also one whose extension got lost on the way: the content decides.
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): restorer.open(url, profiles: profiles, context: context)
            case .failure(let error): failure = Backup.message(forReading: error)
            }
        }
        .alert(Text(verbatim: failure ?? ""), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        }
    }

    @ViewBuilder
    private var leftOutLines: some View {
        let profileCount = leftOut?.profiles ?? profiles.damagedFileCount, filterCount = leftOut?.filters ?? 0
        Group {
            if profileCount == 1 {
                Text("1 profile is not in the backup, because it is damaged or too large.")
            } else if profileCount > 1 {
                Text("\(profileCount) profiles are not in the backup, because they are damaged or too large.")
            }
            if filterCount == 1 {
                Text("1 filter is not in the backup, because its values are outside the limits.")
            } else if filterCount > 1 {
                Text("\(filterCount) filters are not in the backup, because their values are outside the limits.")
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.dim)
    }

    private func create() {
        isWriting = true
        Task {
            defer { isWriting = false }
            do {
                let filters = try context.fetch(FetchDescriptor<NDFilter>(sortBy: [SortDescriptor(\.createdAt)])).map { Backup.Filter($0) }
                let folder = profiles.directory, settings = Backup.Settings(from: .standard)
                let backup = try await Task.detached {
                    try BackupFiles.create(filters: filters, profileFolder: folder, settings: settings)
                }.value
                leftOut = (backup.contents.profilesLeftOut, backup.contents.filtersLeftOut)
                shared = SharedFile(url: backup.url)
            } catch {
                failure = Backup.message(forCreating: error)
            }
        }
    }
}

/// The iOS share sheet: Files and iCloud Drive, Mail, AirDrop, Messages.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The content of the window above the app: nothing but the sheet.
struct BackupRestoreSheet: View {
    let restorer: BackupRestorer
    let profiles: ProfileStore
    let context: ModelContext
    let onClose: () -> Void
    @State private var isShown = false

    var body: some View {
        Color.clear
            .onAppear { isShown = true }
            .sheet(isPresented: $isShown, onDismiss: onClose) {
                BackupRestoreView(restorer: restorer) { restorer.restore(profiles: profiles, context: context) }
                    .tint(Theme.accent)
            }
    }
}

/// What the opened file holds, the question, and the result.
private struct BackupRestoreView: View {
    let restorer: BackupRestorer
    let restore: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                switch restorer.state {
                case .checking, nil:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Checking the file …").foregroundStyle(Theme.dim)
                    }
                case .question(let contents, let plan):
                    question(contents, plan: plan)
                case .done(let outcome):
                    result(outcome)
                case .failed(let message):
                    Text(verbatim: message)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isOver {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                } else {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
        .onChange(of: step) { AccessibilityNotification.ScreenChanged().post() }
    }

    /// Nothing is left to decide.
    private var isOver: Bool {
        step == 2 || step == 1 && !restorer.offersRestore
    }

    private var step: Int {
        switch restorer.state {
        case .checking, nil: 0
        case .question: 1
        case .done, .failed: 2
        }
    }

    @ViewBuilder
    private func question(_ contents: Backup.Contents, plan: Backup.Plan) -> some View {
        let preview = plan.outcome
        Section {
            Text(verbatim: restorer.fileName)
            LabeledContent("Created") {
                if contents.isDatePlausible {
                    Text(contents.created, format: .dateTime.day().month().year().hour().minute())
                } else {
                    Text("Unknown")
                }
            }
            LabeledContent("Own profiles", value: Backup.preview(added: preview.profilesAdded, known: preview.profilesKnown))
            LabeledContent("Filters", value: Backup.preview(added: preview.filtersAdded, known: preview.filtersKnown))
            notes(preview)
        } header: {
            switch preview.question {
            case .restore: Text("Restore this backup?")
            case .allThere: Text("Everything in this backup is already there")
            case .nothingToAdd: Text("Nothing to add from this backup")
            }
        } footer: {
            if preview.settingsApplied {
                Text("There are no own profiles and filters on this iPhone yet, so the settings are taken from the backup, too.")
            } else if !restorer.offersRestore {
                Text("The settings on this iPhone were not changed.")
            } else if !plan.isPhoneEmpty {
                Text("Your existing profiles and filters stay unchanged.")
            }
        }
        if restorer.offersRestore {
            Section {
                Button("Restore", action: restore)
            }
        }
    }

    @ViewBuilder
    private func result(_ outcome: Backup.Outcome) -> some View {
        Section {
            LabeledContent("Profiles added", value: outcome.profilesAdded, format: .number)
            if outcome.profilesKnown > 0 {
                LabeledContent("Profiles already there", value: outcome.profilesKnown, format: .number)
            }
            LabeledContent("Filters added", value: outcome.filtersAdded, format: .number)
            if outcome.filtersKnown > 0 {
                LabeledContent("Filters already there", value: outcome.filtersKnown, format: .number)
            }
            notes(outcome)
        } header: {
            Text("Backup restored")
        } footer: {
            Text(outcome.settingsApplied ? "The settings were taken from the backup, too."
                : "The settings on this iPhone were not changed.")
        }
    }

    /// What of the file is not taken.
    @ViewBuilder
    private func notes(_ outcome: Backup.Outcome) -> some View {
        let differing = outcome.profilesDiffering, newer = outcome.profilesNewer
        let profilesLeftOut = outcome.profilesLeftOut, filtersLeftOut = outcome.filtersLeftOut
        Group {
            if differing == 1 {
                Text("1 profile on this iPhone differs from the backup and stays as it is.")
            } else if differing > 1 {
                Text("\(differing) profiles on this iPhone differ from the backup and stay as they are.")
            }
            if newer == 1 {
                Text("1 profile needs a newer version of the app.")
            } else if newer > 1 {
                Text("\(newer) profiles need a newer version of the app.")
            }
            if profilesLeftOut == 1 {
                Text("1 profile could not be read.")
            } else if profilesLeftOut > 1 {
                Text("\(profilesLeftOut) profiles could not be read.")
            }
            if filtersLeftOut == 1 {
                Text("1 filter could not be read.")
            } else if filtersLeftOut > 1 {
                Text("\(filtersLeftOut) filters could not be read.")
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.dim)
    }
}

extension Backup.Contents {
    /// The date comes from the file and is only shown when it is between 2000 and 2100.
    var isDatePlausible: Bool { Backup.plausibleDates.contains(created) }
}
