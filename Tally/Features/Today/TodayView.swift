import SwiftUI
import SwiftData

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var addingTo: Meal?
    @State private var editing: LogEntry?
    @State private var showingGoals = false

    var body: some View {
        NavigationStack {
            DayLog(day: day, addingTo: $addingTo, editing: $editing)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Previous day", systemImage: "chevron.left") { shift(-1) }
                    }
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.headline)
                            .onTapGesture { day = Calendar.current.startOfDay(for: .now) }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Next day", systemImage: "chevron.right") { shift(1) }
                        Button("Goals", systemImage: "target") { showingGoals = true }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    Button {
                        addingTo = Meal.current()
                    } label: {
                        Label("Add food", systemImage: "plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("addFood")
                }
        }
        .sheet(item: $addingTo) { meal in
            AddFoodView(day: day, meal: meal)
        }
        .sheet(item: $editing) { entry in
            NavigationStack { EditEntryView(entry: entry) }
        }
        .sheet(isPresented: $showingGoals) { GoalsView() }
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        if cal.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func shift(_ days: Int) {
        day = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
    }
}

/// The list for one day; a separate view so its @Query follows `day`.
private struct DayLog: View {
    @Environment(\.modelContext) private var context
    @Query private var entries: [LogEntry]
    @Binding var addingTo: Meal?
    @Binding var editing: LogEntry?
    @AppStorage(Goals.kcalKey) private var kcalGoal = Goals.defaults[Goals.kcalKey]!
    @AppStorage(Goals.proteinKey) private var proteinGoal = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!

    init(day: Date, addingTo: Binding<Meal?>, editing: Binding<LogEntry?>) {
        _entries = Query(LogEntry.day(day))
        _addingTo = addingTo
        _editing = editing
    }

    var body: some View {
        let total = entries.reduce(Nutrition.zero) { $0 + $1.nutrition }
        List {
            Section {
                SummaryCard(total: total, kcalGoal: kcalGoal, proteinGoal: proteinGoal,
                            carbsGoal: carbsGoal, fatGoal: fatGoal)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)

            ForEach(Meal.allCases) { meal in
                let items = entries.filter { $0.meal == meal }
                Section {
                    ForEach(items) { entry in
                        Button { editing = entry } label: { EntryRow(entry: entry) }
                            .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        for i in offsets { context.delete(items[i]) }
                    }
                    Button {
                        addingTo = meal
                    } label: {
                        Label("Add to \(meal.title.lowercased())", systemImage: "plus.circle")
                            .font(.subheadline)
                    }
                } header: {
                    HStack {
                        Label(meal.title, systemImage: meal.icon)
                        Spacer()
                        if !items.isEmpty {
                            Text("\(Int(items.reduce(0) { $0 + $1.kcal }.rounded())) kcal")
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct EntryRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).lineLimit(2)
                Text([entry.brand, entry.amountDescription].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                Text("P \(grams(entry.protein)) · C \(grams(entry.carbs)) · F \(grams(entry.fat))")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Text("\(Int(entry.kcal.rounded()))")
                .font(.body.weight(.semibold)).monospacedDigit()
        }
        .contentShape(Rectangle())
    }

    private func grams(_ g: Double) -> String { "\(Int(g.rounded()))g" }
}

private struct SummaryCard: View {
    let total: Nutrition
    let kcalGoal, proteinGoal, carbsGoal, fatGoal: Double

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 20) {
                ZStack {
                    Circle().stroke(.quaternary, lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: min(1, total.kcal / max(1, kcalGoal)))
                        .stroke(total.kcal > kcalGoal ? Color.orange : Color.accentColor,
                                style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(Int(total.kcal.rounded()))").font(.title2.bold()).monospacedDigit()
                        Text("kcal").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 110, height: 110)
                .animation(.smooth, value: total.kcal)

                VStack(alignment: .leading, spacing: 4) {
                    let remaining = kcalGoal - total.kcal
                    Text(remaining >= 0 ? "\(Int(remaining.rounded())) left" : "\(Int(-remaining.rounded())) over")
                        .font(.title3.bold()).monospacedDigit()
                    Text("Goal \(Int(kcalGoal)) kcal").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                MacroBar(name: "Protein", value: total.protein, goal: proteinGoal, color: .pink)
                MacroBar(name: "Carbs", value: total.carbs, goal: carbsGoal, color: .blue)
                MacroBar(name: "Fat", value: total.fat, goal: fatGoal, color: .yellow)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal)
        .padding(.top, 4)
    }
}

private struct MacroBar: View {
    let name: String
    let value: Double
    let goal: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            ProgressView(value: min(value, goal), total: max(goal, 1)).tint(color)
            Text("\(Int(value.rounded())) / \(Int(goal))g").font(.caption.weight(.medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    TodayView().modelContainer(for: LogEntry.self, inMemory: true)
}
