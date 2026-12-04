import SwiftUI
import SwiftData

/// Pick an amount and log it (or change an existing entry).
struct FoodDetailView: View {
    enum Mode {
        case add(day: Date, meal: Meal)
        case edit(LogEntry)
    }

    @Environment(\.modelContext) private var context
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
    @FocusState private var amountFocused: Bool

    var body: some View {
        Group {
            if let food {
                form(food)
            } else if loadFailed {
                ContentUnavailableView("Food not found", systemImage: "questionmark.circle",
                                       description: Text("It may have been removed from the food database."))
            } else {
                ProgressView()
            }
        }
        .navigationTitle(isEditing ? "Edit entry" : "Add food")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var isEditing: Bool { if case .edit = mode { true } else { false } }
    private var quantity: Double? {
        let normalized = quantityText.replacingOccurrences(of: ",", with: ".")
        return Double(normalized).flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }

    private func form(_ food: FoodDetail) -> some View {
        let grams = (quantity ?? 0) * portion.grams
        let n = food.nutrition(grams: grams)
        return Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(food.summary.name).font(.title3.weight(.semibold))
                    if let brand = food.summary.brand {
                        Text(brand).foregroundStyle(.secondary)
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

            Section("Meal") {
                Picker("Meal", selection: $meal) {
                    ForEach(Meal.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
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
                    MacroCell(name: "Protein", grams: n.protein, color: .pink)
                    MacroCell(name: "Carbs", grams: n.carbs, color: .blue)
                    MacroCell(name: "Fat", grams: n.fat, color: .yellow)
                }
                if let fiber = n.fiber { row("Fiber", "\(format(fiber)) g") }
                if let sugar = n.sugar { row("Sugar", "\(format(sugar)) g") }
                if let sodium = n.sodium { row("Sodium", "\(Int(sodium.rounded())) mg") }
            } header: {
                Text("Nutrition")
            } footer: {
                if let year = food.dataYear {
                    Text("From the chain's published menu data (\(String(year))). Menus change, so numbers may differ today.")
                }
            }

            if case .edit(let entry) = mode {
                Section {
                    Button("Delete entry", role: .destructive) {
                        context.delete(entry)
                        onDone()
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { amountFocused = false }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                save(food)
            } label: {
                Text(isEditing ? "Save" : "Add to \(meal.title)")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(quantity == nil)
            .padding(.horizontal).padding(.bottom, 8)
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
        }
        let unit: String? = if case .edit(let entry) = mode { entry.unitLabel } else { initialUnit }
        let q: Double? = if case .edit(let entry) = mode { entry.quantity } else { initialQuantity }
        if let unit, let match = detail.portions.first(where: { $0.label == unit }) {
            portion = match
            quantityText = (q ?? 1).formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
        } else if let first = detail.portions.first, first != .gram {
            portion = first
            quantityText = "1"
        } else {
            portion = .gram
            quantityText = "100"
        }
        food = detail
    }

    private func save(_ food: FoodDetail) {
        guard let quantity else { return }
        FoodLibrary.remember(food, context: context)  // so it reopens from recents even without its database
        switch mode {
        case .add(let day, _):
            context.insert(LogEntry(date: Self.timestamp(on: day), meal: meal, food: food, quantity: quantity, portion: portion))
        case .edit(let entry):
            entry.update(food: food, quantity: quantity, portion: portion, meal: meal)
        }
        onDone()
    }

    /// Today: now. Another day: that day at the current time of day.
    static func timestamp(on day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        if calendar.isDate(day, inSameDayAs: now) { return now }
        let t = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0, second: t.second ?? 0, of: day) ?? day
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
            } else {
                ContentUnavailableView("Can't edit this entry", systemImage: "pencil.slash")
            }
        }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }
}
