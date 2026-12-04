import SwiftUI
import SwiftData

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var addingTo: Meal?
    @State private var editing: LogEntry?
    @State private var showingGoals = false
    @State private var copyingMeal: MealRef?
    @State private var savingMeal: MealRef?
    @State private var showingCalendar = false
    @State private var showingWeek = false
    @State private var banner: CopyBanner?

    /// A meal on a day, e.g. Tuesday's dinner.
    struct MealRef: Identifiable, Hashable {
        let day: Date
        let meal: Meal
        var id: String { "\(day.timeIntervalSince1970)-\(meal.rawValue)" }
    }

    /// "Copied 3 items to Dinner" with Undo.
    struct CopyBanner: Identifiable {
        let id = UUID()
        let text: String
        let copies: [LogEntry]
    }

    var body: some View {
        NavigationStack {
            DayLog(day: day, addingTo: $addingTo, editing: $editing,
                   copy: copy, chooseCopyTarget: { copyingMeal = $0 }, saveMeal: { savingMeal = $0 })
                .safeAreaInset(edge: .top, spacing: 0) {
                    WeekStrip(day: $day)
                        .background(.bar)
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button("Week", systemImage: "chart.bar.xaxis") { showingWeek = true }
                            .accessibilityIdentifier("weekButton")
                        if !Calendar.current.isDateInToday(day) {
                            Button("Today") { withAnimation(.snappy) { day = Calendar.current.startOfDay(for: .now) } }
                                .accessibilityIdentifier("todayButton")
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        Button { showingCalendar = true } label: {
                            HStack(spacing: 4) {
                                Text(title).font(.headline).foregroundStyle(.primary)
                                Image(systemName: "calendar").font(.subheadline)
                            }
                        }
                        .accessibilityLabel("\(title), open calendar")
                        .accessibilityIdentifier("calendarButton")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Goals", systemImage: "target") { showingGoals = true }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 0) {
                    if let banner {
                        UndoBanner(text: banner.text, undoIdentifier: "undoCopy") { undo(banner) }
                            .id(banner.id)
                    }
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
                .sensoryFeedback(.success, trigger: banner?.id)
        }
        .sheet(item: $addingTo) { meal in
            AddFoodView(day: day, meal: meal)
        }
        .sheet(item: $editing) { entry in
            NavigationStack { EditEntryView(entry: entry) }
        }
        .sheet(isPresented: $showingGoals) { GoalsView() }
        .sheet(isPresented: $showingCalendar) {
            MonthCalendarView(selected: day) { picked in day = picked }
        }
        .sheet(isPresented: $showingWeek) {
            WeekView(week: day) { picked in day = picked }
        }
        .sheet(item: $savingMeal) { ref in
            SaveMealView(from: ref)
        }
        .sheet(item: $copyingMeal) { from in
            CopyMealView(from: from) { copies, to in
                copyingMeal = nil
                copied(copies, to: to)
            }
        }
    }

    /// Copies a meal's entries to `meal` on `to`, with Undo.
    private func copy(_ entries: [LogEntry], to: Date, meal: Meal) {
        let copies = MealCopy.copy(entries, to: to, meal: meal, context: context)
        copied(copies, to: MealRef(day: to, meal: meal))
    }

    private func copied(_ copies: [LogEntry], to: MealRef) {
        guard !copies.isEmpty else { return }
        let items = copies.count == 1 ? copies[0].name : "\(copies.count) items"
        let place = Calendar.current.isDate(to.day, inSameDayAs: day)
            ? to.meal.title
            : "\(Self.dayName(to.day))'s \(to.meal.title.lowercased())"
        let new = CopyBanner(text: "Copied \(items) to \(place)", copies: copies)
        withAnimation(.snappy) { banner = new }
        Task {
            try? await Task.sleep(for: UndoBanner.duration)
            if banner?.id == new.id { withAnimation(.snappy) { banner = nil } }
        }
    }

    private func undo(_ b: CopyBanner) {
        for entry in b.copies { context.delete(entry) }
        withAnimation(.snappy) { banner = nil }
    }

    /// "today", "tomorrow", "Fri, Dec 4"
    static func dayName(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "today" }
        if cal.isDateInYesterday(date) { return "yesterday" }
        if cal.isDateInTomorrow(date) { return "tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        if cal.isDateInTomorrow(day) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

}

/// The list for one day; a separate view so its @Query follows `day`.
private struct DayLog: View {
    @Environment(\.modelContext) private var context
    @Query private var entries: [LogEntry]
    /// The day before, for "Copy yesterday's dinner".
    @Query private var previous: [LogEntry]
    let day: Date
    @Binding var addingTo: Meal?
    @Binding var editing: LogEntry?
    var copy: (_ entries: [LogEntry], _ to: Date, _ meal: Meal) -> Void
    var chooseCopyTarget: (TodayView.MealRef) -> Void
    var saveMeal: (TodayView.MealRef) -> Void
    @AppStorage(Goals.proteinKey) private var proteinGoal = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!
    private var goals = GoalSettings()
    /// Calories burned on `day`, from Apple Health.
    @State private var burned: Burned?

    init(day: Date, addingTo: Binding<Meal?>, editing: Binding<LogEntry?>,
         copy: @escaping ([LogEntry], Date, Meal) -> Void, chooseCopyTarget: @escaping (TodayView.MealRef) -> Void,
         saveMeal: @escaping (TodayView.MealRef) -> Void) {
        let cal = Calendar.current
        self.day = cal.startOfDay(for: day)
        _entries = Query(LogEntry.day(day))
        _previous = Query(LogEntry.day(cal.date(byAdding: .day, value: -1, to: day) ?? day))
        _addingTo = addingTo
        _editing = editing
        self.copy = copy
        self.chooseCopyTarget = chooseCopyTarget
        self.saveMeal = saveMeal
    }

    private var dayBefore: Date { Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day }

    var body: some View {
        let total = entries.reduce(Nutrition.zero) { $0 + $1.nutrition }
        List {
            Section {
                let goal = goals.goal(burned)
                let scale = goals.macroScale(goal: goal)
                SummaryCard(total: total, kcalGoal: goals.kcalGoal, goal: goal,
                            proteinGoal: (proteinGoal * scale).rounded(), carbsGoal: (carbsGoal * scale).rounded(),
                            fatGoal: (fatGoal * scale).rounded(),
                            burned: burned, mode: goals.mode)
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
                    let before = previous.filter { $0.meal == meal }
                    if items.isEmpty, !before.isEmpty {
                        copyFromDayBeforeRow(meal, before)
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
                            mealMenu(meal, items)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .task(id: BurnedKey(start: day, health: goals.burnedKey)) {
            burned = await goals.burned(on: [day])[day]
        }
    }

    /// "Copy yesterday's dinner · 3 items · 640 kcal", on a meal with nothing logged yet.
    private func copyFromDayBeforeRow(_ meal: Meal, _ entries: [LogEntry]) -> some View {
        let isToday = Calendar.current.isDateInToday(day)
        let title = isToday
            ? "Copy yesterday's \(meal.title.lowercased())"
            : "Copy \(meal.title.lowercased()) from \(TodayView.dayName(dayBefore))"
        return Button {
            copy(entries, day, meal)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline)
                    Text(entries.map(\.name).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(MealCopy.summary(entries))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            } icon: {
                Image(systemName: "arrow.uturn.down.circle")
            }
        }
        .accessibilityIdentifier("copyDayBefore.\(meal.rawValue)")
    }

    /// "…" on a meal's header: copy it to today, or to any day and meal.
    private func mealMenu(_ meal: Meal, _ items: [LogEntry]) -> some View {
        Menu {
            if !Calendar.current.isDateInToday(day) {
                Button("Copy to today's \(meal.title.lowercased())", systemImage: "arrow.right.circle") {
                    copy(items, Calendar.current.startOfDay(for: .now), meal)
                }
            }
            Button("Copy to…", systemImage: "doc.on.doc") {
                chooseCopyTarget(TodayView.MealRef(day: day, meal: meal))
            }
            Divider()
            Button("Save as a meal…", systemImage: "square.stack.3d.up") {
                saveMeal(TodayView.MealRef(day: day, meal: meal))
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body)
                .padding(.leading, 4)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(meal.title) options")
        .accessibilityIdentifier("mealMenu.\(meal.rawValue)")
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
    /// The fixed goal from Goals, and the day's goal (which may come from Health).
    let kcalGoal, goal: Double
    /// Already scaled to the day's goal when set as % of calories.
    let proteinGoal, carbsGoal, fatGoal: Double
    /// Calories burned from Apple Health; nil when not connected or no data.
    var burned: Burned?
    var mode = CalorieGoal.Mode.fixed

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 20) {
                ZStack {
                    Circle().stroke(.quaternary, lineWidth: 12)
                    Circle()
                        .trim(from: 0, to: min(1, total.kcal / max(1, goal)))
                        .stroke(total.kcal > goal ? Color.orange : Color.accentColor,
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
                    let remaining = goal - total.kcal
                    Text(remaining >= 0 ? "\(Int(remaining.rounded())) left" : "\(Int(-remaining.rounded())) over")
                        .font(.title3.bold()).monospacedDigit()
                    // Plus exercise shows the fixed goal, with "+412 burned" under it. Maintenance shows
                    // the day's goal: "Maintenance" when eating at it, "Goal" when adjusted from it.
                    let fromHealth = mode.isMaintenance && CalorieGoal.usesHealth(burned: burned, mode: mode)
                    let goalName = fromHealth && mode.adjust == 0 ? "Maintenance" : "Goal"
                    let goalNumber = (fromHealth ? goal : kcalGoal).kcalText
                    // Maintenance numbers can be too wide next to the ring; drop "kcal" before truncating.
                    ViewThatFits(in: .horizontal) {
                        Text("\(goalName) \(goalNumber) kcal")
                        Text("\(goalName) \(goalNumber)")
                    }
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .accessibilityIdentifier("today.goal")
                    burnedLine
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

    /// "🔥 2,180 resting + 412 active" at maintenance, "🔥 2,592 burned − 500" adjusted from it,
    /// otherwise "🔥 412 burned" (active).
    @ViewBuilder private var burnedLine: some View {
        let active = (burned?.active ?? 0).kcalText
        if mode.isMaintenance, let resting = burned?.resting, resting > 0 {
            let detail = "Maintenance from Apple Health: \(resting.kcalText) resting and \(active) active calories"
            let adjust = mode.adjust
            if adjust == 0 {
                flame("\(resting.kcalText) resting + \(active) active", label: detail)
            } else {
                let total = (burned?.total ?? 0).kcalText
                let change = abs(adjust).kcalText
                flame("\(total) burned \(adjust < 0 ? "−" : "+") \(change)",
                      label: detail + (adjust < 0 ? ", minus \(change) to lose weight" : ", plus \(change) to gain weight"))
            }
        } else {
            if let a = burned?.active {
                let n = a.kcalText
                flame(mode == .plusExercise ? "+\(n) burned" : "\(n) burned",
                      label: "\(n) active calories burned, from Apple Health" + (mode == .plusExercise ? ", added to your goal" : ""))
            }
            if mode.isMaintenance {
                Text("No resting calories in Health, so using your goal")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.noResting")
            }
        }
    }

    private func flame(_ text: String, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "flame.fill").foregroundStyle(.orange)
            Text(text).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityIdentifier("today.burned")
    }
}

struct MacroBar: View {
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
    TodayView().modelContainer(for: LogEntry.self, inMemory: true).environment(AppleHealth())
}

private extension Double {
    /// Whole kcal with grouping, e.g. "2,180".
    var kcalText: String { Int(rounded()).formatted() }
}
