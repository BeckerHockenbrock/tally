import SwiftUI
import SwiftData

/// "Copy to…": pick a day and meal for one of your meals.
struct CopyMealView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let from: TodayView.MealRef
    /// Called with the copies and where they went.
    var onCopied: ([LogEntry], TodayView.MealRef) -> Void

    @State private var day: Date
    @State private var meal: Meal
    @State private var entries: [LogEntry] = []

    init(from: TodayView.MealRef, onCopied: @escaping ([LogEntry], TodayView.MealRef) -> Void) {
        self.from = from
        self.onCopied = onCopied
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        // Another day's meal usually goes to today; today's to tomorrow.
        let start = cal.isDate(from.day, inSameDayAs: today) ? cal.date(byAdding: .day, value: 1, to: today)! : today
        _day = State(initialValue: start)
        _meal = State(initialValue: from.meal)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(entries) { e in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.name).lineLimit(1)
                                Text(e.amountDescription).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(Int(e.kcal.rounded()))").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("\(TodayView.dayName(from.day).capitalizedFirst)'s \(from.meal.title.lowercased())")
                } footer: {
                    if !entries.isEmpty { Text(MealCopy.summary(entries)) }
                }

                Section("Copy to") {
                    DatePicker("Day", selection: $day, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                    Picker("Meal", selection: $meal) {
                        ForEach(Meal.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("Copy \(from.meal.title.lowercased())")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: copy) {
                    Text(isSameMeal ? "Pick another day or meal" : "Copy to \(TodayView.dayName(day))'s \(meal.title.lowercased())")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(entries.isEmpty || isSameMeal)
                .padding(.horizontal).padding(.vertical, 8)
                .background(Color(.systemGroupedBackground))
                .accessibilityIdentifier("copyMeal.copy")
            }
            .onAppear {
                entries = MealCopy.entries(on: from.day, meal: from.meal, context: context)
            }
        }
    }

    /// Copying a meal onto itself would just double it.
    private var isSameMeal: Bool {
        meal == from.meal && Calendar.current.isDate(day, inSameDayAs: from.day)
    }

    private func copy() {
        let target = Calendar.current.startOfDay(for: day)
        let copies = MealCopy.copy(entries, to: target, meal: meal, context: context)
        onCopied(copies, TodayView.MealRef(day: target, meal: meal))
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
