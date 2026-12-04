import SwiftUI
import SwiftData

struct AddFoodView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let day: Date
    let meal: Meal

    @State private var query = ""
    @State private var results: [FoodSummary] = []
    @State private var searching = false
    @State private var searchFocused = true
    @State private var selected: Selection?
    @State private var scanning = false
    /// Read from the diary each time the sheet opens.
    @State private var usage = FoodUsage([])
    /// Your logged and scanned foods, for "Your foods" in search.
    @State private var personal: [FoodSearch.Personal] = []
    @State private var loaded = false
    private var pack = BrandedPack.shared

    init(day: Date, meal: Meal) {
        self.day = day
        self.meal = meal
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
            .task(id: SearchKey(query: query, packInstalled: pack.state == .installed, loaded: loaded)) {
                await runSearch()
            }
            .onAppear(perform: loadUsage)
            .sheet(isPresented: $scanning) {
                ScanView(onFound: { id in
                    select(id)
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
        let loaded: Bool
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
        let usual = usage.recents(for: meal)
        let others = usage.recents(excluding: Set(usual.map(\.sourceID)))
        if usual.isEmpty && others.isEmpty {
            ContentUnavailableView("Search for a food", systemImage: "magnifyingglass",
                                   description: Text("Try “egg”, “banana”, “greek yogurt” or “oatmeal”."))
                .listRowSeparator(.hidden)
        }
        if !usual.isEmpty {
            Section("Usual for \(meal.title)") { recentRows(usual) }
        }
        if !others.isEmpty {
            Section("Recent") { recentRows(others) }
        }
    }

    private func recentRows(_ uses: [FoodUsage.Use]) -> some View {
        ForEach(uses, id: \.sourceID) { use in
            Button {
                selected = Selection(sourceID: use.sourceID, lastQuantity: use.quantity, lastUnit: use.unitLabel)
            } label: {
                FoodRow(name: use.name,
                        subtitle: [use.brand, "\(use.amountDescription) · \(Int(use.kcal.rounded())) kcal"]
                            .compactMap { $0 }.joined(separator: " · "))
            }
            .accessibilityIdentifier("recent.\(use.sourceID)")
        }
    }

    @ViewBuilder private var resultsSection: some View {
        if results.isEmpty && !searching {
            ContentUnavailableView.search(text: query).listRowSeparator(.hidden)
        }
        let mine = results.filter(\.personal)
        if mine.isEmpty {
            resultRows(results)
        } else {
            Section("Your foods") { resultRows(mine) }
            Section("All foods") { resultRows(results.filter { !$0.personal }) }
        }
    }

    private func resultRows(_ foods: [FoodSummary]) -> some View {
        ForEach(foods, id: \.sourceID) { food in
            Button { select(food.sourceID) } label: {
                FoodRow(name: food.name, subtitle: food.subtitle, badge: food.kind == "restaurant" ? "Restaurant" : nil)
            }
            .accessibilityIdentifier("result.\(food.sourceID)")
        }
    }

    /// Opens a food, pre-filled with the amount you logged last time.
    private func select(_ sourceID: String) {
        let last = usage.last(sourceID) ?? Self.lastUse(sourceID, context: context)
        selected = Selection(sourceID: sourceID, lastQuantity: last?.quantity, lastUnit: last?.unitLabel)
    }

    /// The newest entry for a food, however old (usage only reads the last 180 days).
    private static func lastUse(_ sourceID: String, context: ModelContext) -> FoodUsage.Use? {
        var d = FetchDescriptor<LogEntry>(predicate: #Predicate { $0.foodSourceID == sourceID },
                                          sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first?.use
    }

    private func loadUsage() {
        guard !loaded else { return }
        usage = FoodUsage.load(context)
        let foods = (try? context.fetch(FetchDescriptor<UserFood>())) ?? []
        personal = foods.map { FoodSearch.Personal(summary: $0.detail.summary, usage: usage.score($0.sourceID)) }
        loaded = true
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
        let found = await db.search(q, personal: personal)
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
