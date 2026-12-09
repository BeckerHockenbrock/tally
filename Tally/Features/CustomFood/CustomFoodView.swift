import SwiftUI
import SwiftData

/// Enter a food from its nutrition label (numbers per serving), or edit one you made.
struct CustomFoodView: View {
    @Environment(\.modelContext) private var context
    /// The food being edited; nil when creating.
    private let editingID: String?
    private let barcode: String?
    /// Called with the saved food.
    var onSaved: (FoodDetail) -> Void
    var onDeleted: (() -> Void)?

    @State private var name: String
    @State private var brand: String
    @State private var servingLabel: String
    @State private var amountText: String
    @State private var unit: CustomFood.Unit
    @State private var kcalText: String
    @State private var proteinText: String
    @State private var carbsText: String
    @State private var fatText: String
    @State private var fiberText: String
    @State private var sugarText: String
    @State private var sodiumText: String
    @State private var caffeineText: String
    @State private var confirmingDelete = false
    @FocusState private var focused: Field?

    enum Field: Hashable { case name, brand, serving, amount, kcal, protein, carbs, fat, fiber, sugar, sodium, caffeine }

    /// A new food, optionally named after what you searched for, or for a barcode that wasn't found.
    init(name: String = "", barcode: String? = nil, onSaved: @escaping (FoodDetail) -> Void) {
        var draft = CustomFood()
        draft.name = name
        draft.barcode = barcode.flatMap(Barcode.normalized)
        self.init(draft: draft, editingID: nil, onSaved: onSaved, onDeleted: nil)
    }

    init(editing food: FoodDetail, barcode: String?, onSaved: @escaping (FoodDetail) -> Void,
         onDeleted: @escaping () -> Void) {
        self.init(draft: CustomFood(food, barcode: barcode), editingID: food.summary.sourceID,
                  onSaved: onSaved, onDeleted: onDeleted)
    }

    private init(draft: CustomFood, editingID: String?, onSaved: @escaping (FoodDetail) -> Void,
                 onDeleted: (() -> Void)?) {
        self.editingID = editingID
        barcode = draft.barcode
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        func t(_ x: Double?) -> String { x.map(CustomFood.format) ?? "" }
        _name = State(initialValue: draft.name)
        _brand = State(initialValue: draft.brand)
        // "1 serving" is the placeholder, so typing "1 slice" doesn't append to it.
        _servingLabel = State(initialValue: draft.servingLabel == CustomFood.defaultServing ? "" : draft.servingLabel)
        _amountText = State(initialValue: t(draft.servingAmount))
        _unit = State(initialValue: draft.servingUnit)
        _kcalText = State(initialValue: t(draft.kcal))
        _proteinText = State(initialValue: t(draft.protein))
        _carbsText = State(initialValue: t(draft.carbs))
        _fatText = State(initialValue: t(draft.fat))
        _fiberText = State(initialValue: t(draft.fiber))
        _sugarText = State(initialValue: t(draft.sugar))
        _sodiumText = State(initialValue: t(draft.sodium))
        _caffeineText = State(initialValue: t(draft.caffeine))
    }

    private var isEditing: Bool { editingID != nil }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                    .focused($focused, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focused = .brand }
                    .accessibilityIdentifier("customFood.name")
                TextField("Brand (optional)", text: $brand)
                    .focused($focused, equals: .brand)
                    .submitLabel(.next)
                    .onSubmit { focused = .serving }
            } footer: {
                if let barcode {
                    Text("Barcode \(barcode). Scanning it again finds this food.")
                }
            }

            Section {
                HStack {
                    Text("Serving")
                    Spacer()
                    TextField(CustomFood.defaultServing, text: $servingLabel)
                        .multilineTextAlignment(.trailing)
                        .focused($focused, equals: .serving)
                        .submitLabel(.next)
                        .onSubmit { focused = .amount }
                        .accessibilityIdentifier("customFood.serving")
                }
                HStack {
                    Text("Size")
                    Spacer()
                    TextField("Optional", text: $amountText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focused, equals: .amount)
                        .frame(maxWidth: 100)
                        .monospacedDigit()
                        .accessibilityIdentifier("customFood.amount")
                    Picker("Unit", selection: $unit) {
                        ForEach(CustomFood.Unit.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 84)
                }
            } header: {
                Text("Serving")
            } footer: {
                Text(amountText.isEmpty
                     ? "As on the label, e.g. \"2 cookies\" and 28 g. Without a size, the food is logged by the serving only."
                     : "You can also log it in grams and ounces.")
            }

            Section {
                numberRow("Calories", "kcal", $kcalText, .kcal,
                          placeholder: draft.macroKcal.map(CustomFood.format) ?? "0")
                    .accessibilityIdentifier("customFood.kcal")
                numberRow("Protein", "g", $proteinText, .protein)
                numberRow("Carbs", "g", $carbsText, .carbs)
                numberRow("Fat", "g", $fatText, .fat)
                numberRow("Fiber", "g", $fiberText, .fiber, placeholder: "–")
                numberRow("Sugar", "g", $sugarText, .sugar, placeholder: "–")
                numberRow("Sodium", "mg", $sodiumText, .sodium, placeholder: "–")
                numberRow("Caffeine", "mg", $caffeineText, .caffeine, placeholder: "–")
                    .accessibilityIdentifier("customFood.caffeine")
            } header: {
                Text("Nutrition per serving")
            } footer: {
                if kcalText.isEmpty, let k = draft.macroKcal {
                    Text("Calories left blank: \(CustomFood.format(k)) kcal from the macros.")
                }
            }

            if isEditing {
                Section {
                    Button("Delete food", role: .destructive) { confirmingDelete = true }
                        .accessibilityIdentifier("customFood.delete")
                        // On the button, so the confirmation points at it.
                        .confirmationDialog("Delete \(name)?", isPresented: $confirmingDelete,
                                            titleVisibility: .visible) {
                            Button("Delete food", role: .destructive, action: delete)
                        } message: {
                            Text("It's removed from search and My Foods. Entries you've already logged keep their numbers.")
                        }
                } footer: {
                    Text("Entries you've already logged keep their numbers.")
                }
            }
        }
        .navigationTitle(isEditing ? "Edit food" : "Create food")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if !isEditing { focused = name.isEmpty ? .name : .serving } }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Text(isEditing ? "Save" : "Save food")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.primary)
            .disabled(!canSave)
            .accessibilityIdentifier("customFood.save")
            .padding(.horizontal).padding(.vertical, 8)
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

    /// nil for blank; .nan for text that isn't a number, so it can't be saved.
    private static func number(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return nil }
        return Double(t.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil } ?? .nan
    }

    private var draft: CustomFood {
        var d = CustomFood()
        d.name = name
        d.brand = brand
        d.servingLabel = servingLabel
        d.servingAmount = Self.number(amountText)
        d.servingUnit = unit
        d.kcal = Self.number(kcalText)
        d.protein = Self.number(proteinText)
        d.carbs = Self.number(carbsText)
        d.fat = Self.number(fatText)
        d.fiber = Self.number(fiberText)
        d.sugar = Self.number(sugarText)
        d.sodium = Self.number(sodiumText)
        d.caffeine = Self.number(caffeineText)
        d.barcode = barcode
        return d
    }

    private var canSave: Bool {
        let d = draft
        let numbers = [d.servingAmount, d.kcal, d.protein, d.carbs, d.fat, d.fiber, d.sugar, d.sodium, d.caffeine]
        return d.isValid && !numbers.contains { $0?.isNaN == true }
    }

    private func save() {
        guard canSave, let saved = FoodLibrary.saveCustom(draft, sourceID: editingID, context: context) else { return }
        onSaved(saved)
    }

    private func delete() {
        guard let editingID, let food = FoodLibrary.saved(sourceID: editingID, context: context) else { return }
        context.delete(food)
        onDeleted?()
    }
}
