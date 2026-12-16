import SwiftUI
import SwiftData

/// A saved meal: its foods, rename it, add or remove foods, and log it all to the chosen meal.
struct SavedMealView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let saved: SavedMeal
    let day: Date
    let meal: Meal
    /// Called after logging, with the new entries.
    var onLogged: ([LogEntry]) -> Void

    @State private var name = ""
    @State private var rows: [MealRow] = []
    @State private var loaded = false
    @State private var picking = false
    @State private var confirmingDelete = false

    var body: some View {
        FlatForm {
            Section("Name") {
                TextField("Meal name", text: $name)
                    .onSubmit(commitName)
                    .accessibilityIdentifier("savedMeal.name")
            }
            MealFoodsSection(rows: rows, onAdd: { picking = true }, onDelete: { offsets in
                guard rows.count > offsets.count else { confirmingDelete = true; return }
                rows.remove(atOffsets: offsets)
                commitItems()
            })
            Section {
                Button("Delete meal", role: .destructive) { confirmingDelete = true }
                    .accessibilityIdentifier("savedMeal.delete")
            } footer: {
                Text("Foods you've already logged from it stay in your diary.")
            }
        }
        .navigationTitle(name.isEmpty ? saved.name : name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: log) {
                Text("Add to \(meal.title)")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.primary)
            .disabled(rows.isEmpty)
            .padding(.horizontal).padding(.vertical, 8)
            .background(Theme.background)
            .accessibilityIdentifier("savedMeal.log")
        }
        .sheet(isPresented: $picking) {
            Group {
                AddFoodView(picking: MealRows.picker(name: name.isEmpty ? saved.name : name, rows: $rows,
                                                     changed: commitItems))
            }
            .presentationBackground(Theme.background)
        }
        .confirmationDialog("Delete “\(saved.name)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete meal", role: .destructive) {
                context.delete(saved)
                dismiss()
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = saved.name
            rows = saved.items.map { MealRow(item: $0) }
        }
        .onDisappear(perform: commitName)
    }

    private func commitName() {
        let clean = SavedMeals.cleanName(name)
        guard !saved.isDeleted, !clean.isEmpty, clean != saved.name else { return }
        saved.name = clean
    }

    private func commitItems() {
        guard !saved.isDeleted, !rows.isEmpty else { return }
        saved.items = rows.map(\.item)
    }

    private func log() {
        commitName()
        let entries = SavedMeals.log(saved, to: day, meal: meal, context: context)
        onLogged(entries)
    }
}
