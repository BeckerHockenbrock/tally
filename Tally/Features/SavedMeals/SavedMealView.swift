import SwiftUI
import SwiftData

/// A saved meal: its foods, rename or trim it, and log it all to the chosen meal.
struct SavedMealView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let saved: SavedMeal
    let day: Date
    let meal: Meal
    /// Called after logging, with the new entries.
    var onLogged: ([LogEntry]) -> Void

    @State private var name = ""
    @State private var items: [SavedMeal.Item] = []
    @State private var confirmingDelete = false

    var body: some View {
        let total = items.reduce(Nutrition.zero) { $0 + $1.nutrition }
        Form {
            Section("Name") {
                TextField("Meal name", text: $name)
                    .onSubmit(commitName)
                    .accessibilityIdentifier("savedMeal.name")
            }
            Section {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).lineLimit(2)
                            Text([item.brand, item.amountDescription].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int(item.kcal.rounded()))").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .onDelete { offsets in
                    guard items.count > offsets.count else { confirmingDelete = true; return }
                    items.remove(atOffsets: offsets)
                    saved.items = items
                }
            } header: {
                Text("Foods")
            } footer: {
                Text("\(Int(total.kcal.rounded())) kcal · P \(Int(total.protein.rounded()))g · C \(Int(total.carbs.rounded()))g · F \(Int(total.fat.rounded()))g")
                    .monospacedDigit()
            }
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
            .buttonStyle(.borderedProminent)
            .disabled(items.isEmpty)
            .padding(.horizontal).padding(.vertical, 8)
            .background(Color(.systemGroupedBackground))
            .accessibilityIdentifier("savedMeal.log")
        }
        .confirmationDialog("Delete “\(saved.name)”?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete meal", role: .destructive) {
                context.delete(saved)
                dismiss()
            }
        }
        .onAppear {
            name = saved.name
            items = saved.items
        }
        .onDisappear(perform: commitName)
    }

    private func commitName() {
        let clean = SavedMeals.cleanName(name)
        guard !saved.isDeleted, !clean.isEmpty, clean != saved.name else { return }
        saved.name = clean
    }

    private func log() {
        commitName()
        let entries = SavedMeals.log(saved, to: day, meal: meal, context: context)
        onLogged(entries)
    }
}
