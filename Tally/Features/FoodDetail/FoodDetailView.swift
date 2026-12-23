import AppIntents
import SwiftUI
import SwiftData

/// Pick an amount and log it (or change an existing entry).
struct FoodDetailView: View {
    enum Mode {
        case add(day: Date, meal: Meal)
        case edit(LogEntry)
        /// Picks an amount for a saved meal being built; nothing is logged.
        case pick(MealPicker)
        /// Changes the amount of a food the coach found; nothing is logged.
        case adjust((Double, Portion) -> Void)
    }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let sourceID: String
    let mode: Mode
    var initialQuantity: Double?
    var initialUnit: String?
    var onDone: () -> Void

    @State private var food: FoodDetail?
    @State private var loadFailed = false
    @State private var quantityText = "1"
    @State private var portion: Portion = .gram
    @State private var meal: Meal = .breakfast
    @State private var favorite = false
    @State private var editingFood = false
    @FocusState private var amountFocused: Bool

    var body: some View {
        Group {
            if let food {
                form(food)
            } else if loadFailed {
                ContentUnavailableView {
                    Label("Food not found", systemImage: "questionmark.circle")
                } description: {
                    Text("It may have been deleted or removed from the food database.")
                } actions: {
                    // Still lets you remove the entry (e.g. a food you created and then deleted).
                    if case .edit(let entry) = mode {
                        Button("Delete entry", role: .destructive) {
                            context.delete(entry)
                            onDone()
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(isEditing ? "Edit entry" : isPicking ? "Add to meal" : isAdjusting ? "Change amount" : "Add food")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // Siri can act on the food you're looking at: "log this to dinner", "how much protein is in this".
        .userActivity("com.tally.food", element: food?.summary) { summary, activity in
            FoodEntity.activity(activity, for: summary)
        }
    }

    private var isEditing: Bool { if case .edit = mode { true } else { false } }
    private var isPicking: Bool { if case .pick = mode { true } else { false } }
    private var isAdjusting: Bool { if case .adjust = mode { true } else { false } }
    private var quantity: Double? {
        let normalized = quantityText.replacingOccurrences(of: ",", with: ".")
        return Double(normalized).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }

    private func form(_ food: FoodDetail) -> some View {
        let grams = (quantity ?? 0) * portion.grams
        let n = food.nutrition(grams: grams).labelRounded
        return Form {
            Section {
                HStack(spacing: 14) {
                    FoodIconView(key: food.summary.icon, brand: food.summary.brand, size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(food.summary.name).font(.title3.weight(.semibold))
                            if food.summary.verified { VerifiedBadge(size: .body) }
                        }
                        if let brand = food.summary.brand {
                            Text(brand).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Amount") {
                HStack {
                    TextField("Amount", text: $quantityText)
                        .keyboardType(.decimalPad)
                        .focused($amountFocused)
                        .font(.title3.monospacedDigit())
                        .frame(maxWidth: 90)
                        .accessibilityIdentifier("amount")
                    Picker("Unit", selection: $portion) {
                        ForEach(food.portions) { p in
                            Text(unitLabel(p, food)).tag(p)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if portion != .gram, !food.summary.servingOnly {
                    Text("\(format(grams)) g").font(.caption).foregroundStyle(.secondary)
                }
            }

            if !isPicking, !isAdjusting {
                Section("Meal") {
                    Picker("Meal", selection: $meal) {
                        ForEach(Meal.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(n.kcal.rounded()))").font(.largeTitle.bold()).monospacedDigit()
                    Text("kcal").foregroundStyle(.secondary)
                    Spacer()
                }
                .contentTransition(.numericText())
                .animation(.snappy, value: n.kcal)
                HStack {
                    MacroCell(name: "Protein", grams: n.protein, color: Theme.protein)
                    MacroCell(name: "Carbs", grams: n.carbs, color: Theme.carbs)
                    MacroCell(name: "Fat", grams: n.fat, color: Theme.fat)
                }
                if let fiber = n.fiber { row("Fiber", "\(format(fiber)) g") }
                if let sugar = n.sugar { row("Sugar", "\(format(sugar)) g") }
                if let sodium = n.sodium { row("Sodium", "\(Int(sodium.rounded())) mg") }
                if let caffeine = n.amount(.caffeine), caffeine > 0 {
                    row("Caffeine", Micronutrient.caffeine.format(caffeine))
                }
            } header: {
                Text("Nutrition")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if food.summary.verified {
                        Label(food.summary.kind == "restaurant"
                              ? "Verified: from the chain's own current nutrition guide, and the numbers add up."
                              : "Verified: these numbers match USDA's lab measurements for this food.",
                              systemImage: "checkmark.seal.fill")
                    }
                    if let year = food.dataYear {
                        Text("From the chain's published menu data (\(String(year))). Menus change, so numbers may differ today.")
                    }
                }
            }

            MicronutrientSection(nutrition: n)

            if case .edit(let entry) = mode {
                Section {
                    Button("Delete entry", role: .destructive) {
                        context.delete(entry)
                        onDone()
                    }
                }
            }
        }
        .sheet(isPresented: $editingFood) {
            NavigationStack {
                CustomFoodView(editing: food, barcode: FoodLibrary.saved(sourceID: sourceID, context: context)?.barcode,
                               onSaved: { saved in
                                   editingFood = false
                                   reload(saved)
                               }, onDeleted: {
                                   editingFood = false
                                   dismiss()
                               })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingFood = false } }
                }
            }
        }
        .toolbar {
            if CustomFood.isCustom(sourceID) {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editingFood = true }
                        .accessibilityIdentifier("editFood")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    favorite.toggle()
                    FoodLibrary.setFavorite(food, favorite, context: context)
                } label: {
                    Label(favorite ? "Remove from favorites" : "Add to favorites",
                          systemImage: favorite ? "star.fill" : "star")
                }
                .tint(favorite ? .yellow : nil)
                .sensoryFeedback(.selection, trigger: favorite)
                .accessibilityIdentifier("favorite")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { amountFocused = false }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                save(food)
            } label: {
                Text(isEditing ? "Save" : isPicking ? "Add to meal" : isAdjusting ? "Update" : "Add to \(meal.title)")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.primary)
            .disabled(quantity == nil)
            // Clear of the keyboard's toolbar, which would take taps on the button's lower half.
            .padding(.horizontal).padding(.bottom, amountFocused ? 52 : 8)
            .accessibilityIdentifier("addToDiary")
        }
    }

    /// "1 large (50 g)"; units and labels that already say their size ("1 drink (16 fl oz)") stay as they are.
    private func unitLabel(_ p: Portion, _ food: FoodDetail) -> String {
        if p == .gram || p == .ounce || food.summary.servingOnly || p.label.contains("(") { return p.label }
        return "\(p.label) (\(format(p.grams)) g)"
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label); Spacer(); Text(value).foregroundStyle(.secondary).monospacedDigit() }
    }

    private func format(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(0...1))) }

    private func load() async {
        guard food == nil else { return }
        guard let detail = await FoodLibrary.detail(sourceID: sourceID, context: context) else {
            loadFailed = true
            return
        }
        switch mode {
        case .add(_, let m): meal = m
        case .edit(let entry): meal = entry.meal
        case .pick, .adjust: break
        }
        let unit: String? = if case .edit(let entry) = mode { entry.unitLabel } else { initialUnit }
        let q: Double? = if case .edit(let entry) = mode { entry.quantity } else { initialQuantity }
        let logged: Double? = if case .edit(let entry) = mode { entry.grams } else { nil }
        let start = detail.startingAmount(quantity: q, unit: unit, grams: logged)
        portion = start.portion
        quantityText = start.quantity.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        favorite = FoodLibrary.isFavorite(sourceID: sourceID, context: context)
        food = detail
    }

    /// After editing a food you made: keep the amount when its unit still exists.
    private func reload(_ detail: FoodDetail) {
        let start = detail.startingAmount(quantity: quantity, unit: portion.label)
        if start.portion != portion {
            portion = start.portion
            quantityText = start.quantity.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        }
        food = detail
    }

    private func save(_ food: FoodDetail) {
        guard let quantity else { return }
        switch mode {
        case .add(let day, _):
            FoodLibrary.log(food, quantity: quantity, portion: portion, meal: meal, day: day, context: context)
        case .edit(let entry):
            FoodLibrary.remember(food, context: context)
            entry.update(food: food, quantity: quantity, portion: portion, meal: meal)
        case .pick(let picker):
            // Keep a copy, so the food opens again from the meal even without its database.
            FoodLibrary.remember(food, context: context)
            _ = picker.add(SavedMeal.Item(food: food, quantity: quantity, portion: portion))
        case .adjust(let change):
            change(quantity, portion)
        }
        onDone()
    }
}

/// "Vitamins & minerals" for the amount picked: each nutrient the food has data for, with its %DV.
/// Hidden when the food has none (restaurant items, grocery products, custom foods).
private struct MicronutrientSection: View {
    let nutrition: Nutrition
    @State private var expanded = false

    private var listed: [Micronutrient] {
        Micronutrient.allCases.filter { m in m != .caffeine && nutrition.amount(m).map { !m.isTrace($0) } == true }
    }

    var body: some View {
        let items = listed
        if !items.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $expanded) {
                    ForEach(items) { m in
                        let amount = nutrition.amount(m) ?? 0
                        HStack {
                            Text(m.name)
                            Spacer()
                            Text(m.format(amount)).foregroundStyle(.secondary).monospacedDigit()
                            if let percent = m.percentOfDailyValue(amount) {
                                Text(percent)
                                    .foregroundStyle(.tertiary).monospacedDigit()
                                    .frame(minWidth: 44, alignment: .trailing)
                            }
                        }
                    }
                } label: {
                    Text("Vitamins & minerals")
                }
            } footer: {
                if expanded { Text("% of the Daily Value on US nutrition labels.") }
            }
        }
    }
}

private struct MacroCell: View {
    let name: String
    let grams: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text("\(grams.formatted(.number.precision(.fractionLength(0...1)))) g")
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Edit sheet for an existing entry.
struct EditEntryView: View {
    @Environment(\.dismiss) private var dismiss
    let entry: LogEntry

    var body: some View {
        Group {
            if let id = entry.foodSourceID {
                FoodDetailView(sourceID: id, mode: .edit(entry)) { dismiss() }
            } else if entry.isQuickAdd {
                QuickAddView(editing: entry) { dismiss() }
            } else {
                ContentUnavailableView("Can't edit this entry", systemImage: "pencil.slash")
            }
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}
