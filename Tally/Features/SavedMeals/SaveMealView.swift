import SwiftUI
import SwiftData

/// "Save as a meal…": name a logged meal (and pick which of its foods to keep) so it logs in one tap later.
struct SaveMealView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let from: TodayView.MealRef

    @State private var entries: [LogEntry] = []
    @State private var included: Set<UUID> = []
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(SavedMeals.suggestedName(chosen).nilIfEmpty ?? "Meal name", text: $name)
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .accessibilityIdentifier("saveMeal.name")
                } header: {
                    Text("Name")
                } footer: {
                    Text("Log it in one tap from Meals in Add Food, or by searching its name.")
                }

                Section {
                    ForEach(entries) { e in
                        Button {
                            if included.contains(e.id) { included.remove(e.id) } else { included.insert(e.id) }
                        } label: {
                            HStack {
                                Image(systemName: included.contains(e.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included.contains(e.id) ? Color.accentColor : .secondary)
                                    .font(.title3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.name).lineLimit(2)
                                    Text(e.amountDescription).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(Int(e.kcal.rounded()))").monospacedDigit().foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Foods")
                } footer: {
                    if !chosen.isEmpty { Text(MealCopy.summary(chosen)) }
                }
            }
            .navigationTitle("Save as a meal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(chosen.isEmpty || finalName.isEmpty)
                        .accessibilityIdentifier("saveMeal.save")
                }
            }
            .onAppear {
                guard entries.isEmpty else { return }
                entries = MealCopy.entries(on: from.day, meal: from.meal, context: context)
                included = Set(entries.map(\.id))
                nameFocused = true
            }
        }
    }

    private var chosen: [LogEntry] { entries.filter { included.contains($0.id) } }

    /// What you typed, else the suggested name.
    private var finalName: String {
        let typed = SavedMeals.cleanName(name)
        return typed.isEmpty ? SavedMeals.suggestedName(chosen) : typed
    }

    private func save() {
        guard !chosen.isEmpty, !finalName.isEmpty else { return }
        SavedMeals.save(chosen, name: finalName, meal: from.meal, context: context)
        dismiss()
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
