import AppIntents
import SwiftUI
import SwiftData

/// Find a food and log it: History, Favorites and My Foods with one-tap "+", or search everything.
struct AddFoodView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let day: Date

    @State private var meal: Meal
    @State private var tab: Tab = .history
    @State private var query = ""
    @State private var results: [FoodSummary] = []
    @State private var searching = false
    @State private var searchFocused = false
    @State private var path: [Route] = []
    @State private var scanning = false
    /// `start` is applied once, not again when the sheet reappears from a pushed screen.
    @State private var startedFrom = false
    /// Read from the diary each time the sheet opens, and again when a search is cleared (so foods logged from
    /// search show up in History). Not reloaded after a one-tap log in History, so rows don't jump.
    @State private var usage = FoodUsage([])
    @State private var loaded = false
    /// Rows whose "+" just logged, showing a checkmark for a moment.
    @State private var justLoggedIDs: Set<String> = []
    @State private var banner: Banner?
    /// Bumped when you create a food, so the search runs again and finds it.
    @State private var searchRevision = 0
    /// Open Food Facts results for `online.query`, fetched when you tap "Search online".
    @State private var online = Online()
    /// Your logged, scanned and starred foods, for "Your foods" in search and the tabs.
    @Query private var savedFoods: [UserFood]
    @AppStorage(SiriTips.addFoodKey) private var showSiriTip = true
    @Query(filter: #Predicate<UserFood> { $0.favorite }, sort: \UserFood.name) private var favorites: [UserFood]
    @Query private var savedMeals: [SavedMeal]
    private var pack = BrandedPack.shared
    /// Set when this screen fills a saved meal (Create meal) instead of logging to the diary.
    private let picker: MealPicker?

    /// What the sheet opens to. The widgets and controls open it straight to search or the scanner.
    enum Start { case browse, search, scan }
    private var start = Start.browse

    init(day: Date, meal: Meal, start: Start = .browse, query: String = "") {
        self.day = day
        picker = nil
        self.start = start
        _meal = State(initialValue: meal)
        _query = State(initialValue: query)
    }

    /// Picks foods for a saved meal: "+" and Food Detail add to it, and nothing is logged.
    init(picking picker: MealPicker) {
        day = Calendar.current.startOfDay(for: .now)
        self.picker = picker
        _meal = State(initialValue: Meal.current())
    }

    enum Tab: String, CaseIterable, Identifiable {
        case history = "History", favorites = "Favorites", myFoods = "My Foods", meals = "Meals"
        var id: String { rawValue }
    }

    /// What's pushed on the stack. One typed path, because separate `item:` / `isPresented:`
    /// destinations on the same stack sometimes ignored the first tap.
    enum Route: Hashable {
        case food(Selection)
        case quickAdd
        case createFood(name: String, barcode: String?)
        case savedMeal(UUID)
        case createMeal
    }

    struct Selection: Identifiable, Hashable {
        let sourceID: String
        var lastQuantity: Double?
        var lastUnit: String?
        var id: String { sourceID }
    }

    /// "Added Cottage cheese to Dinner" with Undo, after a one-tap log.
    struct Banner: Identifiable {
        let id = UUID()
        let text: String
        let undo: () -> Void
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if FoodDatabase.shared == nil {
                    Label("The food database couldn't be opened. Rebuild the app.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if isSearching {
                    resultsSection
                } else {
                    browseSection
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searchFocused,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods and brands")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .toolbar {
                if let picker {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.accessibilityIdentifier("pickDone")
                    }
                    ToolbarItem(placement: .principal) {
                        Text(picker.mealName.isEmpty ? "Add to meal" : "Add to \(picker.mealName)")
                            .font(.headline).lineLimit(1)
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .principal) { mealMenu }
                }
            }
            .task(id: SearchKey(query: query, packInstalled: pack.state == .installed, loaded: loaded,
                                favorites: favoriteIDs, revision: searchRevision)) {
                await runSearch()
            }
            .onChange(of: query.isEmpty) { _, empty in
                if empty, loaded { usage = FoodUsage.load(context) }
            }
            .onAppear {
                loadUsage()
                guard !startedFrom else { return }
                startedFrom = true
                switch start {
                case .browse: break
                case .search: searchFocused = true
                case .scan: scanning = true
                }
            }
            .safeAreaInset(edge: .bottom) { bannerView }
            .sensoryFeedback(.success, trigger: picker == nil ? nil : banner?.id)
            .sheet(isPresented: $scanning) {
                ScanView(onFound: { id in
                    select(id)
                }, onSearchByName: {
                    searchFocused = true
                }, onCreate: { code in
                    path.append(.createFood(name: "", barcode: code))
                })
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .food(let sel):
                    FoodDetailView(sourceID: sel.sourceID,
                                   mode: childPicker.map { .pick($0) } ?? .add(day: day, meal: meal),
                                   initialQuantity: sel.lastQuantity, initialUnit: sel.lastUnit) {
                        finishedChild()
                    }
                case .quickAdd:
                    if let childPicker {
                        QuickAddView(picking: childPicker) { finishedChild() }
                    } else {
                        QuickAddView(day: day, meal: meal) { dismiss() }
                    }
                case .createFood(let name, let barcode):
                    CustomFoodView(name: name, barcode: barcode) { saved in
                        searchRevision += 1
                        // Straight on to logging it: Food Detail takes the form's place, so Back returns here.
                        path[path.count - 1] = .food(Selection(sourceID: saved.summary.sourceID))
                    }
                case .savedMeal(let id):
                    if let saved = savedMeal(id) {
                        SavedMealView(saved: saved, day: day, meal: meal) { _ in dismiss() }
                    }
                case .createMeal:
                    MealBuilderView(meal: meal) { saved in
                        // On to the new meal, ready to log; Back returns here.
                        path[path.count - 1] = .savedMeal(saved.id)
                    }
                }
            }
        }
    }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    // MARK: Header

    private var mealMenu: some View {
        Menu {
            Picker("Meal", selection: $meal) {
                ForEach(Meal.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(meal.title).font(.headline)
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .foregroundStyle(Theme.accent)
        }
        .accessibilityLabel("Meal: \(meal.title)")
        .accessibilityIdentifier("mealMenu")
    }

    /// No Meals tab while building a meal: meals don't nest.
    private var tabs: [Tab] { picker == nil ? Tab.allCases : [.history, .favorites, .myFoods] }

    private var tabBar: some View {
        HStack(spacing: 22) {
            ForEach(tabs) { t in
                Button {
                    withAnimation(.snappy) { tab = t }
                } label: {
                    VStack(spacing: 6) {
                        Text(t.rawValue)
                            .font(.subheadline.weight(tab == t ? .semibold : .regular))
                            .foregroundStyle(tab == t ? .primary : .secondary)
                        Capsule()
                            .fill(tab == t ? Color.primary : .clear)
                            .frame(height: 2.5)
                    }
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
                .accessibilityIdentifier("tab.\(t.rawValue)")
            }
            Spacer()
        }
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            ActionTile(title: "Barcode scan", systemImage: "barcode.viewfinder") { scanning = true }
                .accessibilityIdentifier("scanBarcodeRow")
            ActionTile(title: "Quick add", systemImage: "plus.magnifyingglass") { path.append(.quickAdd) }
                .accessibilityIdentifier("quickAddTile")
            ActionTile(title: "Create food", systemImage: "square.and.pencil") {
                path.append(.createFood(name: "", barcode: nil))
            }
            .accessibilityIdentifier("createFoodTile")
        }
    }

    // MARK: Browse (empty search)

    @ViewBuilder private var browseSection: some View {
        Group {
            tabBar.padding(.top, 4)
            tiles
            if pack.state != .installed || pack.updateAvailable {
                BrandedPackCard(pack: pack)
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)

        switch tab {
        case .history: historyList
        case .favorites: favoritesList
        case .myFoods: myFoodsList
        case .meals: mealsList
        }
    }

    /// Foods you usually have at this meal, then everything else you've logged lately.
    @ViewBuilder private var historyList: some View {
        // Foods you created and then deleted can't be opened again, so they leave History too.
        let saved = Set(savedFoods.map(\.sourceID))
        let gone = Set(usage.stats.keys.filter { CustomFood.isCustom($0) && !saved.contains($0) })
        let usual = usage.recents(for: meal, excluding: gone)
        let others = usage.recents(excluding: gone.union(usual.map(\.sourceID)), limit: 25)
        let uses = FoodUsage.distinctByName(usual + others)
        if uses.isEmpty {
            emptyState("Nothing logged yet", "clock", "Search for a food or scan a barcode, and it shows up here.")
            if showSiriTip {
                SiriTipView(intent: LogSpokenFoodIntent(), isVisible: $showSiriTip)
                    .siriTipViewStyle(.dark)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("addFood.siriTip")
            }
        } else {
            listHeader("Recently logged")
            ForEach(uses, id: \.sourceID) { use in
                FoodCard(name: use.name, subtitle: subtitle(kcal: use.kcal, amount: use.amountDescription, brand: use.brand),
                         favorite: favoriteIDs.contains(use.sourceID), verified: FoodDatabase.isVerified(use.sourceID),
                         logged: justLoggedIDs.contains(use.sourceID), icons: [use.icon], brand: use.brand,
                         onOpen: { path.append(.food(Selection(sourceID: use.sourceID, lastQuantity: use.quantity,
                                                                      lastUnit: use.unitLabel))) },
                         onLog: { quickLog(use.sourceID) })
                    .accessibilityIdentifier("recent.\(use.sourceID)")
            }
        }
    }

    @ViewBuilder private var favoritesList: some View {
        if favorites.isEmpty {
            emptyState("No favorites yet", "star", "Tap the star on a food to keep it here.")
        } else {
            let sorted = favorites.enumerated()
                .sorted { usage.score($0.element.sourceID) != usage.score($1.element.sourceID)
                    ? usage.score($0.element.sourceID) > usage.score($1.element.sourceID) : $0.offset < $1.offset }
                .map(\.element)
            ForEach(sorted, id: \.sourceID) { food in
                savedFoodCard(food).accessibilityIdentifier("favorite.\(food.sourceID)")
            }
        }
    }

    /// Foods you've created and products you've scanned, newest first.
    @ViewBuilder private var myFoodsList: some View {
        let mine = savedFoods.filter { $0.barcode != nil || CustomFood.isCustom($0.sourceID) }
            .sorted { $0.updatedAt > $1.updatedAt }
        if mine.isEmpty {
            emptyState("No foods of your own yet", "square.and.pencil",
                       "Foods you create from a label and products you scan show up here.")
        } else {
            ForEach(mine, id: \.sourceID) { food in
                savedFoodCard(food).accessibilityIdentifier("myFood.\(food.sourceID)")
            }
        }
    }

    /// Meals you've saved, the ones usually had at this meal first.
    @ViewBuilder private var mealsList: some View {
        createMealRow
        if savedMeals.isEmpty {
            emptyState("No saved meals yet", "square.stack.3d.up",
                       "Create one here, or on Today open a meal's ••• menu and choose Save as a meal. It logs here in one tap.")
        } else {
            ForEach(SavedMeals.sorted(savedMeals, for: meal)) { saved in
                savedMealCard(saved)
            }
        }
    }

    private var createMealRow: some View {
        Button {
            path.append(.createMeal)
        } label: {
            Label("Create a meal", systemImage: "plus.square.on.square")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("createMeal")
    }

    private func savedMealCard(_ saved: SavedMeal) -> some View {
        let key = "meal:\(saved.id.uuidString)"
        return FoodCard(name: saved.name, subtitle: saved.summary, badge: "Meal", badgeColor: .teal,
                        logged: justLoggedIDs.contains(key), icons: saved.items.map(\.icon),
                        onOpen: { path.append(.savedMeal(saved.id)) }, onLog: { quickLog(saved) })
            .accessibilityIdentifier("savedMeal.\(saved.name)")
    }

    private func savedFoodCard(_ food: UserFood) -> some View {
        FoodCard(name: food.name, subtitle: subtitle(for: food.detail.summary), favorite: food.favorite,
                 verified: FoodDatabase.isVerified(food.sourceID), logged: justLoggedIDs.contains(food.sourceID),
                 icons: [food.detail.summary.icon], brand: food.brand,
                 onOpen: { select(food.sourceID) }, onLog: { quickLog(food.sourceID) })
    }

    // MARK: Search results

    @ViewBuilder private var resultsSection: some View {
        if results.isEmpty && !searching && matchingMeals.isEmpty {
            ContentUnavailableView.search(text: query)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        // Nothing has every word you typed ("grandma's zucchini bread"): offer to create it before the near misses.
        let meals = matchingMeals
        let createFirst = !searching && meals.isEmpty && !results.contains { food in
            let words = FoodSearch.queryWords(query)
            return FoodSearch.personalMatches(food, queryWords: words, prefixLast: !query.hasSuffix(" "))
        }
        if createFirst { createFromSearchRow }
        if !meals.isEmpty {
            listHeader("Your meals")
            ForEach(meals) { savedMealCard($0) }
        }
        let mine = results.filter(\.personal)
        if !mine.isEmpty {
            listHeader("Your foods")
            resultCards(mine)
        }
        if !mine.isEmpty || !meals.isEmpty { listHeader("All foods") }
        resultCards(results.filter { !$0.personal })
        if !createFirst && !results.isEmpty { createFromSearchRow }
        if !searching { onlineSection }
    }

    struct Online {
        enum Status: Equatable { case idle, loading, done, failed(String) }
        var query = ""
        var status = Status.idle
        var foods: [FoodDetail] = []
        var failed: Bool { if case .failed = status { true } else { false } }
    }

    /// "Search online" below the results, then what Open Food Facts has that the results don't.
    @ViewBuilder private var onlineSection: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let mine = online.query == q
        if mine, case .failed(let message) = online.status { onlineNote(message) }
        if !mine || online.status == .idle || online.failed {
            Button {
                Task { await searchOnline(q) }
            } label: {
                Label("Search online for “\(q)”", systemImage: "globe")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("searchOnline")
        } else {
            listHeader("Online")
            switch online.status {
            case .loading:
                ProgressView("Searching Open Food Facts…")
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            case .done where online.foods.isEmpty:
                onlineNote("Nothing else on Open Food Facts matches “\(q)”.")
            default:
                ForEach(online.foods, id: \.summary.sourceID) { food in
                    FoodCard(name: food.summary.name, subtitle: subtitle(for: food.summary),
                             logged: justLoggedIDs.contains(food.summary.sourceID),
                             icons: [food.summary.icon], brand: food.summary.brand,
                             onOpen: { select(remembering: food) }, onLog: { quickLog(remembering: food) })
                        .accessibilityIdentifier("online.\(food.summary.sourceID)")
                }
                onlineNote("From Open Food Facts, entered by shoppers. Check the label when it matters.")
            }
        }
    }

    private func onlineNote(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// Your saved meals named like the search (not while building a meal).
    private var matchingMeals: [SavedMeal] {
        picker == nil ? SavedMeals.matching(savedMeals, query: query) : []
    }

    private var createFromSearchRow: some View {
        Button {
            path.append(.createFood(name: Self.foodName(query), barcode: nil))
        } label: {
            Label("Create “\(query.trimmingCharacters(in: .whitespaces))” as a food", systemImage: "square.and.pencil")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        }
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityIdentifier("createFromSearch")
    }

    private func resultCards(_ foods: [FoodSummary]) -> some View {
        ForEach(foods, id: \.sourceID) { food in
            FoodCard(name: food.name, subtitle: subtitle(for: food), badge: food.kind == "restaurant" ? "Restaurant" : nil,
                     favorite: favoriteIDs.contains(food.sourceID), verified: food.verified,
                     logged: justLoggedIDs.contains(food.sourceID), icons: [food.icon], brand: food.brand,
                     onOpen: { select(food.sourceID) }, onLog: { quickLog(food.sourceID) })
                .accessibilityIdentifier("result.\(food.sourceID)")
        }
    }

    // MARK: Rows

    private func listHeader(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.top, 6)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// "protein bar" → "Protein bar": the search as a starting name for a new food.
    private static func foodName(_ query: String) -> String {
        let t = query.trimmingCharacters(in: .whitespaces)
        return t.prefix(1).uppercased() + t.dropFirst()
    }

    private func emptyState(_ title: String, _ image: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: image, description: Text(text))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    /// What "+" logs: last time's amount when you've logged the food, else its default serving.
    private func subtitle(for food: FoodSummary) -> String {
        if let use = usage.last(food.sourceID) {
            return subtitle(kcal: use.kcal, amount: use.amountDescription, brand: use.brand)
        }
        if let p = food.defaultPortion {
            return subtitle(kcal: food.kcal * p.grams / 100, amount: p.label, brand: food.brand)
        }
        return subtitle(kcal: food.kcal, amount: "100 g", brand: food.brand)
    }

    /// "172 kcal, 1 cup · Brand"
    private func subtitle(kcal: Double, amount: String, brand: String?) -> String {
        let main = "\(Int(Nutrition.labelKcal(kcal))) kcal, \(amount)"
        return [main, brand].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var bannerView: some View {
        if let banner {
            UndoBanner(text: banner.text, undoIdentifier: "undoLog") { undo(banner) }
                .id(banner.id)
        }
    }

    // MARK: Actions

    private struct SearchKey: Equatable {
        let query: String
        let packInstalled: Bool
        let loaded: Bool
        let favorites: Set<String>
        let revision: Int
    }

    private var favoriteIDs: Set<String> { Set(favorites.map(\.sourceID)) }

    /// Online results open and log like any food once there's a copy in your foods (as with scans), so they come
    /// back in search, History and Food Detail without the network.
    private func select(remembering food: FoodDetail) {
        remember(food)
        select(food.summary.sourceID)
    }

    private func quickLog(remembering food: FoodDetail) {
        remember(food)
        quickLog(food.summary.sourceID)
    }

    private func remember(_ food: FoodDetail) {
        let id = food.summary.sourceID
        let barcode = id.hasPrefix("off:") ? Barcode.normalized(String(id.dropFirst(4))) : nil
        FoodLibrary.remember(food, barcode: barcode, context: context)
    }

    /// Open Food Facts for the search, minus products already in the results. A product the grocery pack has
    /// (same barcode) is shown as the pack's copy, whose servings were cleaned up.
    private func searchOnline(_ q: String) async {
        online = Online(query: q, status: .loading)
        let status: Online.Status
        var foods: [FoodDetail] = []
        do {
            let shown = Set(results.map(\.sourceID))
            var seen = Set<String>()
            for food in try await OpenFoodFacts.search(q) {
                let code = String(food.summary.sourceID.dropFirst(4))
                let best = await FoodDatabase.shared?.product(barcode: code) ?? food
                if !shown.contains(best.summary.sourceID), seen.insert(best.summary.sourceID).inserted {
                    foods.append(best)
                }
            }
            status = .done
        } catch OpenFoodFacts.LookupError.offline {
            status = .failed("You're offline. Try again when you're connected.")
        } catch {
            status = .failed("Couldn't reach Open Food Facts. Try again in a moment.")
        }
        guard online.query == q else { return }  // the search changed while this ran
        online = Online(query: q, status: status, foods: foods)
    }

    /// Opens a food, pre-filled with the amount you logged last time.
    private func select(_ sourceID: String) {
        let last = lastUse(sourceID)
        path.append(.food(Selection(sourceID: sourceID, lastQuantity: last?.quantity, lastUnit: last?.unitLabel)))
    }

    /// "+": logs last time's amount (or the default serving) to the chosen meal without leaving the screen.
    private func quickLog(_ sourceID: String) {
        Task {
            guard let food = await FoodLibrary.detail(sourceID: sourceID, context: context) else { return }
            let last = lastUse(sourceID)
            let start = food.startingAmount(quantity: last?.quantity, unit: last?.unitLabel)
            justLoggedIDs.insert(sourceID)
            if let picker {
                FoodLibrary.remember(food, context: context)
                let item = SavedMeal.Item(food: food, quantity: start.quantity, portion: start.portion)
                let id = picker.add(item)
                show(Banner(text: pickedText(item, picker), undo: { picker.remove(id) }))
            } else {
                let actions = DiaryActions(context: context)
                let logged = actions.log(food, quantity: start.quantity, portion: start.portion, meal: meal, day: day)
                show(Banner(text: "Added \(logged.name) to \(meal.title) · \(Int(logged.kcal)) kcal",
                            undo: { actions.undo(logged) }))
            }
            try? await Task.sleep(for: .seconds(1.5))
            justLoggedIDs.remove(sourceID)
        }
    }

    /// Shows the banner for 6 s, time enough to Undo.
    private func show(_ new: Banner) {
        withAnimation(.snappy) { banner = new }
        Task {
            try? await Task.sleep(for: UndoBanner.duration)
            if banner?.id == new.id { withAnimation(.snappy) { banner = nil } }
        }
    }

    private func pickedText(_ item: SavedMeal.Item, _ picker: MealPicker) -> String {
        let to = picker.mealName.isEmpty ? "the meal" : picker.mealName
        return "Added \(item.name) to \(to) · \(Int(item.nutrition.kcal)) kcal"
    }

    /// The picker handed to Food Detail and Quick add: adds like ours, with the same Undo banner.
    private var childPicker: MealPicker? {
        picker.map { picker in
            MealPicker(mealName: picker.mealName, add: { item in
                let id = picker.add(item)
                show(Banner(text: pickedText(item, picker), undo: { picker.remove(id) }))
                return id
            }, remove: picker.remove)
        }
    }

    /// A saved meal by id. Falls back to the context, which already has one just created before the query updates.
    private func savedMeal(_ id: UUID) -> SavedMeal? {
        if let saved = savedMeals.first(where: { $0.id == id }) { return saved }
        let descriptor = FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.first
    }

    /// Food Detail or Quick add finished: logging closes the sheet; picking goes back for the next food.
    private func finishedChild() {
        if picker != nil {
            if !path.isEmpty { path.removeLast() }
        } else {
            dismiss()
        }
    }

    /// "+" on a saved meal: logs all its foods to the chosen meal.
    private func quickLog(_ saved: SavedMeal) {
        let key = "meal:\(saved.id.uuidString)"
        let actions = DiaryActions(context: context)
        guard let logged = actions.logSavedMeal(saved, meal: meal, day: day) else { return }
        justLoggedIDs.insert(key)
        show(Banner(text: "Added \(saved.name) to \(meal.title) · \(Int(logged.kcal)) kcal",
                    undo: { actions.undo(logged) }))
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            justLoggedIDs.remove(key)
        }
    }

    private func undo(_ b: Banner) {
        b.undo()
        // An undone food leaves History again. Undo puts things back as they were, so rows don't jump.
        if loaded { usage = FoodUsage.load(context) }
        withAnimation(.snappy) { banner = nil }
    }

    private func lastUse(_ sourceID: String) -> FoodUsage.Use? {
        usage.last(sourceID) ?? Self.lastUse(sourceID, context: context)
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
        loaded = true
    }

    /// Favorites count as foods you log all the time, so they lead "Your foods".
    private var personal: [FoodSearch.Personal] {
        savedFoods.map { food in
            FoodSearch.Personal(summary: food.detail.summary, usage: food.favorite ? 1 : usage.score(food.sourceID))
        }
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

/// A food as a card: tap to open it, "+" to log it straight away.
private struct FoodCard: View {
    let name: String
    let subtitle: String
    var badge: String?
    var badgeColor: Color = .orange
    var favorite = false
    var verified = false
    var logged = false
    /// The food's icon (see `FoodIcons`), or several for a saved meal.
    var icons: [String] = []
    /// The chain or brand, for a chain item's initial.
    var brand: String? = nil
    let onOpen: () -> Void
    let onLog: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    if icons.count > 1 {
                        FoodIconStack(keys: icons, size: 40)
                    } else if let icon = icons.first {
                        FoodIconView(key: icon, brand: brand, size: 40)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(name).font(.body).foregroundStyle(.primary).lineLimit(2)
                            if verified { VerifiedBadge() }
                            if favorite {
                                Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow)
                                    .accessibilityLabel("Favorite")
                            }
                        }
                        HStack(spacing: 6) {
                            Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            if let badge {
                                Text(badge).font(.caption2.weight(.medium))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(badgeColor.opacity(0.15), in: Capsule())
                                    .foregroundStyle(badgeColor)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onLog) {
                Image(systemName: logged ? "checkmark" : "plus")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(logged ? Color.secondary : Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Color(.tertiarySystemFill), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .disabled(logged)
            .accessibilityLabel(logged ? "Added" : "Add \(name)")
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }
}

/// Barcode scan, Quick add.
private struct ActionTile: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage).font(.title2).frame(height: 30)
                Text(title).font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// Offers the grocery-brand pack until it's installed, and shows the download.
private struct BrandedPackCard: View {
    let pack: BrandedPack

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(pack.isUpdate ? "Grocery brands: update available" : "Add grocery brands",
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
                Button(pack.isUpdate ? "Update" : "Download") { pack.download() }.buttonStyle(.bordered)
            case .notInstalled, .installed:
                Button(pack.isUpdate ? "Update" : "Download") { pack.download() }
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
