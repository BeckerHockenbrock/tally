import SwiftUI
import SwiftData

struct AddFoodView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var history: [LogEntry]
    let day: Date
    let meal: Meal

    @State private var query = ""
    @State private var results: [FoodSummary] = []
    @State private var searching = false
    @State private var searchFocused = true
    @State private var selected: Selection?

    init(day: Date, meal: Meal) {
        self.day = day
        self.meal = meal
        var recent = FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        recent.fetchLimit = 200
        _history = Query(recent)
    }

    struct Selection: Identifiable, Hashable {
        let sourceID: String
        var lastQuantity: Double?
        var lastUnit: String?
        var id: String { sourceID }
    }

    var body: some View {
        NavigationStack {
            List {
                if FoodDatabase.shared == nil {
                    Label("The food database couldn't be opened. Rebuild the app.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    recentSection
                } else {
                    resultsSection
                }
            }
            .listStyle(.plain)
            .navigationTitle("Add to \(meal.title)")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searchFocused,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .task(id: query) { await runSearch() }
            .navigationDestination(item: $selected) { sel in
                FoodDetailView(sourceID: sel.sourceID, mode: .add(day: day, meal: meal),
                               initialQuantity: sel.lastQuantity, initialUnit: sel.lastUnit) {
                    dismiss()
                }
            }
        }
    }

    // MARK: Sections

    @ViewBuilder private var recentSection: some View {
        let recents = recentFoods
        if recents.isEmpty {
            ContentUnavailableView("Search for a food", systemImage: "magnifyingglass",
                                   description: Text("Try “egg”, “banana”, “greek yogurt” or “oatmeal”."))
                .listRowSeparator(.hidden)
        } else {
            Section("Recent") {
                ForEach(recents, id: \.foodSourceID) { entry in
                    Button {
                        if let id = entry.foodSourceID {
                            selected = Selection(sourceID: id, lastQuantity: entry.quantity, lastUnit: entry.unitLabel)
                        }
                    } label: {
                        FoodRow(name: entry.name,
                                subtitle: [entry.brand, "\(entry.amountDescription) · \(Int(entry.kcal.rounded())) kcal"]
                                    .compactMap { $0 }.joined(separator: " · "))
                    }
                }
            }
        }
    }

    @ViewBuilder private var resultsSection: some View {
        if results.isEmpty && !searching {
            ContentUnavailableView.search(text: query).listRowSeparator(.hidden)
        }
        ForEach(results) { food in
            Button {
                let last = history.first { $0.foodSourceID == food.sourceID }
                selected = Selection(sourceID: food.sourceID, lastQuantity: last?.quantity, lastUnit: last?.unitLabel)
            } label: {
                FoodRow(name: food.name, subtitle: food.subtitle, badge: food.kind == "restaurant" ? "Restaurant" : nil)
            }
            .accessibilityIdentifier("result.\(food.sourceID)")
        }
    }

    /// Most recent entry per food, newest first.
    private var recentFoods: [LogEntry] {
        var seen = Set<String>()
        return history.filter { entry in
            guard let id = entry.foodSourceID else { return false }
            return seen.insert(id).inserted
        }
        .prefix(15).map { $0 }
    }

    private func runSearch() async {
        let q = query
        guard !q.trimmingCharacters(in: .whitespaces).isEmpty, let db = FoodDatabase.shared else {
            results = []
            return
        }
        searching = true
        try? await Task.sleep(for: .milliseconds(80))  // debounce fast typing
        guard !Task.isCancelled else { return }
        let found = await db.search(q)
        guard !Task.isCancelled else { return }
        results = found
        searching = false
    }
}

private struct FoodRow: View {
    let name: String
    let subtitle: String
    var badge: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).foregroundStyle(.primary).lineLimit(2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let badge {
                Text(badge).font(.caption2.weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.orange.opacity(0.15), in: Capsule())
                    .foregroundStyle(.orange)
            }
        }
        .contentShape(Rectangle())
    }
}
