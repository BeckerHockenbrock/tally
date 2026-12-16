import SwiftUI
import SwiftData

/// A food in a meal being built or edited, with an id so Undo and deletes find it.
struct MealRow: Identifiable {
    let id = UUID()
    var item: SavedMeal.Item
}

/// "Create a meal": name it and add foods (search, history, scan, quick add) without logging anything.
struct MealBuilderView: View {
    @Environment(\.modelContext) private var context
    let meal: Meal
    var onSaved: (SavedMeal) -> Void

    @State private var name = ""
    @State private var rows: [MealRow] = []
    @State private var picking = false

    var body: some View {
        FlatForm {
            Section {
                TextField(SavedMeals.suggestedName(items: rows.map(\.item)).nilIfEmpty ?? "e.g. My Chipotle bowl",
                          text: $name)
                    .accessibilityIdentifier("mealBuilder.name")
            } header: {
                Text("Name")
            }
            MealFoodsSection(rows: rows, onAdd: { picking = true }, onDelete: { rows.remove(atOffsets: $0) })
        }
        .navigationTitle("New meal")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Text("Save meal").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.primary)
            .disabled(rows.isEmpty || finalName.isEmpty)
            .padding(.horizontal).padding(.vertical, 8)
            .background(Theme.background)
            .accessibilityIdentifier("mealBuilder.save")
        }
        .sheet(isPresented: $picking) {
            Group {
                AddFoodView(picking: MealRows.picker(name: SavedMeals.cleanName(name), rows: $rows))
            }
            .presentationBackground(Theme.background)
        }
    }

    /// What you typed, else the suggested name.
    private var finalName: String {
        let typed = SavedMeals.cleanName(name)
        return typed.isEmpty ? SavedMeals.suggestedName(items: rows.map(\.item)) : typed
    }

    private func save() {
        guard !rows.isEmpty, !finalName.isEmpty else { return }
        let saved = SavedMeals.create(name: finalName, items: rows.map(\.item), meal: meal, context: context)
        onSaved(saved)
    }
}

enum MealRows {
    /// A picker that adds to and removes from `rows`, calling `changed` after each.
    static func picker(name: String, rows: Binding<[MealRow]>, changed: @escaping () -> Void = {}) -> MealPicker {
        MealPicker(mealName: name, add: { item in
            let row = MealRow(item: item)
            rows.wrappedValue.append(row)
            changed()
            return row.id
        }, remove: { id in
            rows.wrappedValue.removeAll { $0.id == id }
            changed()
        })
    }
}

/// The foods of a meal, an "Add food" row, and the totals.
struct MealFoodsSection: View {
    let rows: [MealRow]
    var onAdd: () -> Void
    var onDelete: (IndexSet) -> Void

    var body: some View {
        let total = rows.reduce(Nutrition.zero) { $0 + $1.item.nutrition }
        Section {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.item.name).lineLimit(2)
                        Text([row.item.brand, row.item.amountDescription].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(Int(row.item.nutrition.kcal))").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .onDelete(perform: onDelete)
            Button(action: onAdd) {
                Label("Add food", systemImage: "plus.circle")
            }
            .accessibilityIdentifier("meal.addFood")
        } header: {
            Text("Foods")
        } footer: {
            if !rows.isEmpty {
                Text("\(Int(total.kcal.rounded())) kcal · P \(Int(total.protein.rounded()))g · C \(Int(total.carbs.rounded()))g · F \(Int(total.fat.rounded()))g")
                    .monospacedDigit()
            }
        }
    }
}
