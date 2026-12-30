import SwiftData
import SwiftUI

struct InventoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \NDFilter.stops) private var filters: [NDFilter]
    @State private var showAdd = false
    /// The filters the app asks about.
    @State private var removal: Removal?
    @State private var asksRemoval = false
    @State private var saveFailed = false

    private struct Removal {
        let filters: [NDFilter]
        /// Fixed, because the title still shows while the question closes.
        let count: Int
        /// One line per filter, e.g. "ND64/PL · Freewell".
        let names: String
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(Exposure.inventoryStops, id: \.self) { stops in
                            let owned = filters.contains { $0.stops == stops }
                            Button { toggle(stops) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: owned ? "checkmark.circle.fill" : "circle")
                                        .font(.subheadline)
                                    Text(Exposure.ndLabel(stops: stops))
                                        .font(Theme.display(16))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(owned ? Theme.accent.opacity(0.2) : Theme.chip,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(owned ? Theme.accent : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                } header: {
                    Text("What do you own?")
                } footer: {
                    Text("Tap to add, tap again to remove. For brand or ND/PL, use “+” at the top right.")
                }

                Section {
                    if filters.isEmpty {
                        Text("No filters yet.")
                            .foregroundStyle(Theme.dim)
                    }
                    ForEach(filters) { filter in
                        HStack {
                            Text(filter.label)
                                .font(Theme.display(20, weight: .bold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 120, alignment: .leading)
                            VStack(alignment: .leading) {
                                Text("\(filter.stops) stops")
                                if !filter.brand.isEmpty {
                                    Text(filter.brand).font(.caption).foregroundStyle(Theme.dim)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        remove(offsets.map { filters[$0] })
                    }
                } header: {
                    Text("Your filters")
                } footer: {
                    if !filters.isEmpty { Text("Swipe left to delete.") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Filters")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAdd) { AddFilterSheet() }
            .alert(removal?.count == 1 ? Text("Remove 1 filter?") : Text("Remove \(removal?.count ?? 0) filters?"),
                   isPresented: $asksRemoval, presenting: removal) { removal in
                Button("Remove", role: .destructive) { remove(removal.filters) }
                Button("Cancel", role: .cancel) {}
            } message: { Text(verbatim: $0.names) }
            .saveFailureAlert($saveFailed)
        }
    }

    /// Adds a plain filter of that strength, or removes all filters of that strength. Asks
    /// first when more than one plain filter would go.
    private func toggle(_ stops: Int) {
        let existing = filters.filter { $0.stops == stops }
        if existing.isEmpty {
            saveFailed = !context.saves { $0.insert(NDFilter(stops: stops)) }
        } else if NDFilter.removalNeedsQuestion(existing) {
            removal = Removal(filters: existing, count: existing.count, names: existing
                .map { $0.brand.isEmpty ? $0.label : "\($0.label) · \($0.brand)" }.joined(separator: "\n"))
            asksRemoval = true
        } else {
            remove(existing)
        }
    }

    private func remove(_ filters: [NDFilter]) {
        saveFailed = !context.saves { filters.forEach($0.delete) }
    }
}

private extension ModelContext {
    /// False when the change could not be stored; then it is undone.
    func saves(_ change: (ModelContext) -> Void) -> Bool { (try? changeFilters(change)) != nil }
}

private extension View {
    func saveFailureAlert(_ isPresented: Binding<Bool>) -> some View {
        alert("The filters could not be saved.", isPresented: isPresented) { Button("OK") {} }
    }
}

private struct AddFilterSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var stops = 4
    @State private var brand = ""
    @State private var polarizer = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Strength", selection: $stops) {
                    ForEach(Exposure.inventoryStops, id: \.self) {
                        Text("\(Exposure.ndLabel(stops: $0))  ·  \($0) stops").tag($0)
                    }
                }
                TextField("Brand (optional)", text: $brand)
                Toggle("With polarizer (ND/PL)", isOn: $polarizer)
            }
            .navigationTitle("Add filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let filter = NDFilter(stops: stops, brand: brand.trimmingCharacters(in: .whitespaces), isPolarizer: polarizer)
                        // After a failure the sheet stays open with everything typed.
                        if context.saves({ $0.insert(filter) }) { dismiss() } else { saveFailed = true }
                    }
                }
            }
            .saveFailureAlert($saveFailed)
        }
        .presentationDetents([.medium])
    }
}
