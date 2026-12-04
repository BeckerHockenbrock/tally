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
    @State private var scanning = false
    private var pack = BrandedPack.shared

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
                ToolbarItem(placement: .primaryAction) {
                    Button { scanning = true } label: { Label("Scan barcode", systemImage: "barcode.viewfinder") }
                        .accessibilityIdentifier("scanBarcode")
                }
            }
            .task(id: SearchKey(query: query, packInstalled: pack.state == .installed)) { await runSearch() }
            .sheet(isPresented: $scanning) {
                ScanView(onFound: { id in
                    let last = history.first { $0.foodSourceID == id }
                    selected = Selection(sourceID: id, lastQuantity: last?.quantity, lastUnit: last?.unitLabel)
                }, onSearchByName: {
                    searchFocused = true
                })
            }
            .navigationDestination(item: $selected) { sel in
                FoodDetailView(sourceID: sel.sourceID, mode: .add(day: day, meal: meal),
                               initialQuantity: sel.lastQuantity, initialUnit: sel.lastUnit) {
                    dismiss()
                }
            }
        }
    }

    // MARK: Sections

    private struct SearchKey: Equatable {
        let query: String
        let packInstalled: Bool
    }

    @ViewBuilder private var recentSection: some View {
        // Also here because the toolbar button hides while the search field is active.
        Button { scanning = true } label: {
            Label("Scan a barcode", systemImage: "barcode.viewfinder")
        }
        .accessibilityIdentifier("scanBarcodeRow")
        if pack.state != .installed || pack.updateAvailable {
            BrandedPackCard(pack: pack)
        }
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

/// Offers the grocery-brand pack until it's installed, and shows the download.
private struct BrandedPackCard: View {
    let pack: BrandedPack

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(pack.updateAvailable ? "Grocery brands: update available" : "Add grocery brands",
                  systemImage: "cart")
                .font(.headline)
            Text("About \(foodsText) US products for search and offline barcode scans. A one-time \(pack.sizeDescription) download; Wi-Fi recommended.")
                .font(.caption)
                .foregroundStyle(.secondary)
            switch pack.state {
            case .downloading(let fraction):
                ProgressView(value: fraction) {
                    Text("Downloading… \(Int((fraction * 100).rounded()))%").font(.caption)
                }
                Button("Cancel", role: .cancel) { pack.cancel() }.font(.callout)
            case .verifying:
                ProgressView { Text("Checking the download…").font(.caption) }
            case .failed(let message):
                Text(message).font(.caption).foregroundStyle(.orange)
                Button("Download") { pack.download() }.buttonStyle(.bordered)
            case .notInstalled, .installed:
                Button(pack.updateAvailable ? "Update" : "Download") { pack.download() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("downloadBrandedPack")
            }
        }
        .padding(.vertical, 6)
        .listRowSeparator(.hidden)
    }

    private var foodsText: String {
        let n = pack.manifest?.foods ?? 0
        return n >= 1000 ? "\(n / 1000)k" : "\(n)"
    }
}
