import SwiftUI
import SwiftData

/// Log calories and macros without a food ("Restaurant dinner, about 900"), or edit such an entry.
struct QuickAddView: View {
    @Environment(\.modelContext) private var context
    private let day: Date?
    private let entry: LogEntry?
    /// Filling a saved meal instead of the diary.
    private var picker: MealPicker?
    var onDone: () -> Void

    @State private var name = ""
    @State private var kcalText = ""
    @State private var proteinText = ""
    @State private var carbsText = ""
    @State private var fatText = ""
    @State private var meal: Meal
    @FocusState private var focused: Field?

    enum Field { case name, kcal, protein, carbs, fat }

    init(day: Date, meal: Meal, onDone: @escaping () -> Void) {
        self.day = day
        entry = nil
        self.onDone = onDone
        _meal = State(initialValue: meal)
    }

    init(picking picker: MealPicker, onDone: @escaping () -> Void) {
        day = nil
        entry = nil
        self.picker = picker
        self.onDone = onDone
        _meal = State(initialValue: .snacks)
    }

    init(editing entry: LogEntry, onDone: @escaping () -> Void) {
        day = nil
        self.entry = entry
        self.onDone = onDone
        _meal = State(initialValue: entry.meal)
        _name = State(initialValue: entry.name == Self.defaultName ? "" : entry.name)
        _kcalText = State(initialValue: Self.text(entry.kcal))
        _proteinText = State(initialValue: entry.protein > 0 ? Self.text(entry.protein) : "")
        _carbsText = State(initialValue: entry.carbs > 0 ? Self.text(entry.carbs) : "")
        _fatText = State(initialValue: entry.fat > 0 ? Self.text(entry.fat) : "")
    }

    static let defaultName = "Quick add"

    var body: some View {
        Form {
            Section {
                TextField("Name (optional)", text: $name)
                    .focused($focused, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focused = .kcal }
            }
            Section {
                numberRow("Calories", "kcal", $kcalText, .kcal, placeholder: macroKcal.map(Self.text) ?? "0")
                    .accessibilityIdentifier("quickAdd.kcal")
                numberRow("Protein", "g", $proteinText, .protein)
                numberRow("Carbs", "g", $carbsText, .carbs)
                numberRow("Fat", "g", $fatText, .fat)
            } footer: {
                if kcalText.isEmpty, let k = macroKcal {
                    Text("Calories left blank: \(Self.text(k)) kcal from the macros.")
                }
            }
            if picker == nil {
                Section("Meal") {
                    Picker("Meal", selection: $meal) {
                        ForEach(Meal.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            if let entry {
                Section {
                    Button("Delete entry", role: .destructive) {
                        context.delete(entry)
                        onDone()
                    }
                }
            }
        }
        .navigationTitle(entry == nil ? "Quick add" : "Edit quick add")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if entry == nil { focused = .kcal } }
        // No keyboard "Done" bar: the save button already sits on the keyboard, and a drag dismisses it.
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Text(entry != nil ? "Save" : picker != nil ? "Add to meal" : "Add to \(meal.title)")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .disabled(nutrition == nil)
            .accessibilityIdentifier("quickAdd.save")
            .padding(.horizontal).padding(.vertical, 8)
            // Opaque, so form rows scrolling underneath don't show through the dimmed (disabled) button.
            .background(Color(.systemGroupedBackground))
        }
    }

    private func numberRow(_ label: String, _ unit: String, _ text: Binding<String>, _ field: Field,
                           placeholder: String = "0") -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(placeholder, text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($focused, equals: field)
                .frame(maxWidth: 100)
                .monospacedDigit()
            Text(unit).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        }
    }

    private static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
    }

    private static func text(_ x: Double) -> String {
        x.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }

    /// Calories from the macros (4 / 4 / 9 kcal per gram), when any macro is filled in.
    private var macroKcal: Double? {
        let (p, c, f) = (Self.number(proteinText), Self.number(carbsText), Self.number(fatText))
        guard p != nil || c != nil || f != nil else { return nil }
        return 4 * (p ?? 0) + 4 * (c ?? 0) + 9 * (f ?? 0)
    }

    /// nil until there's something worth logging, or when a field isn't a number.
    private var nutrition: Nutrition? {
        for t in [kcalText, proteinText, carbsText, fatText] where !t.isEmpty && Self.number(t) == nil { return nil }
        guard let kcal = kcalText.isEmpty ? macroKcal : Self.number(kcalText), kcal > 0 else { return nil }
        return Nutrition(kcal: kcal, protein: Self.number(proteinText) ?? 0, carbs: Self.number(carbsText) ?? 0,
                         fat: Self.number(fatText) ?? 0)
    }

    private func save() {
        guard let nutrition else { return }
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? Self.defaultName : name
        if let picker {
            _ = picker.add(SavedMeal.Item(quickAdd: title, nutrition: nutrition))
        } else if let entry {
            entry.updateQuickAdd(name: title, nutrition: nutrition, meal: meal)
        } else if let day {
            context.insert(LogEntry(date: LogEntry.timestamp(on: day), meal: meal, quickAdd: title, nutrition: nutrition))
        }
        onDone()
    }
}
