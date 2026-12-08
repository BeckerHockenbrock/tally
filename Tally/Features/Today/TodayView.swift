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
    /// What Add Food opens to: set by the widgets and controls (search, scanner).
    @State private var addStart = AddFoodView.Start.browse
    @Environment(\.scenePhase) private var phase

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
        // The widgets open tally://today and tally://week; the controls and Quick log's buttons use OpenTallyIntent.
        .onOpenURL { url in
            if let screen = url.host().flatMap(TallyScreen.init(rawValue:)) { open(screen) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AppRoute.notification)) { _ in
            if let screen = AppRoute.take() { open(screen) }
        }
        .onChange(of: phase, initial: true) { _, new in
            if new == .active, let screen = AppRoute.take() { open(screen) }
        }
        .sheet(item: $addingTo, onDismiss: { addStart = .browse }) { meal in
            AddFoodView(day: day, meal: meal, start: addStart)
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

    /// Goes to a screen a widget or control asked for, on today.
    private func open(_ screen: TallyScreen) {
        withAnimation(.snappy) { day = Calendar.current.startOfDay(for: .now) }
        switch screen {
        case .today:
            break
        case .week:
            showingWeek = true
        case .addFood, .search, .scan:
            // Already adding food: leave it as it is rather than reopening the sheet.
            guard addingTo == nil else { return }
            addStart = screen == .scan ? .scan : screen == .search ? .search : .browse
            addingTo = Meal.current()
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
        VStack(spacing: 14) {
            HStack(spacing: 20) {
                ring
                remainingText
                Spacer(minLength: 0)
            }
            breakdown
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

    private var isOver: Bool { total.kcal > goal }

    /// What you've eaten, against the day's goal.
    private var ring: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 12)
            Circle()
                .trim(from: 0, to: min(1, total.kcal / max(1, goal)))
                .stroke(isOver ? Color.orange : Color.accentColor, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(total.kcal.kcalText).font(.title2.bold()).monospacedDigit()
                Text("eaten").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 110, height: 110)
        .animation(.smooth, value: total.kcal)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(total.kcal.kcalText) kcal eaten")
    }

    /// "1,750 / left of 2,050 kcal", plus the active calories when they don't change the goal.
    private var remainingText: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(abs(goal - total.kcal).kcalText)
                .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                .foregroundStyle(isOver ? Color.orange : .primary)
                .contentTransition(.numericText())
                .animation(.smooth, value: total.kcal)
            Text("\(isOver ? "over" : "left of") \(goal.kcalText) kcal")
                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            if mode == .fixed, let active = burned?.active {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "flame.fill").foregroundStyle(.orange)
                    Text("\(active.kcalText) active").monospacedDigit()
                }
                .font(.subheadline).foregroundStyle(.secondary)
                .padding(.top, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(active.kcalText) active calories burned, from Apple Health")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today.goal")
    }

    /// How Health made the goal: "Resting + Active − Deficit = Goal" or "Base goal + Exercise = Goal".
    @ViewBuilder private var breakdown: some View {
        switch mode {
        case .maintenance(let adjust):
            if let resting = burned?.resting, resting > 0 {
                equation(maintenanceTerms(resting: resting, adjust: adjust),
                         result: Term(adjust == 0 ? "Maintenance" : "Goal", goal))
            } else {
                Text("No resting calories in Health today, so Tally uses your \(kcalGoal.kcalText) kcal goal.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("today.noResting")
            }
        case .plusExercise:
            if let active = burned?.active, active > 0 {
                equation([Term("Base goal", kcalGoal), Term("Exercise", active, op: "+")], result: Term("Goal", goal))
            }
        case .fixed:
            EmptyView()
        }
    }

    private func maintenanceTerms(resting: Double, adjust: Double) -> [Term] {
        var terms = [Term("Resting", resting), Term("Active", burned?.active ?? 0, op: "+")]
        if adjust != 0 {
            terms.append(Term(adjust < 0 ? "Deficit" : "Surplus", abs(adjust), op: adjust < 0 ? "−" : "+"))
        }
        return terms
    }

    private struct Term {
        let label: String
        let value: Double
        var op: String?
        init(_ label: String, _ value: Double, op: String? = nil) {
            self.label = label
            self.value = value
            self.op = op
        }
    }

    private func equation(_ terms: [Term], result: Term) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(terms.enumerated()), id: \.offset) { _, t in
                if let op = t.op { symbol(op) }
                column(t, isResult: false)
            }
            symbol("=")
            column(result, isResult: true)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([terms.first.map { "\($0.value.kcalText) \($0.label.lowercased())" } ?? ""]
            + terms.dropFirst().map { "\($0.op == "+" ? "plus" : "minus") \($0.value.kcalText) \($0.label.lowercased())" }
            + ["equals a \(result.label.lowercased()) of \(result.value.kcalText) kcal, from Apple Health"])
            .joined(separator: " "))
        .accessibilityIdentifier("today.burned")
    }

    private func column(_ t: Term, isResult: Bool) -> some View {
        VStack(spacing: 2) {
            Text(t.value.kcalText)
                .font(.subheadline.weight(isResult ? .bold : .semibold)).monospacedDigit()
                .foregroundStyle(t.label == "Active" || t.label == "Exercise" ? Color.orange : .primary)
            Text(t.label).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity)
    }

    private func symbol(_ op: String) -> some View {
        Text(op).font(.subheadline).foregroundStyle(.tertiary)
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
