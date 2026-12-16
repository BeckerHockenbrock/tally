import SwiftUI
import SwiftData

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Binding var day: Date
    @Binding var addingTo: Meal?
    @State private var editing: LogEntry?
    @State private var showingGoals = false
    @State private var copyingMeal: MealRef?
    @State private var savingMeal: MealRef?
    @State private var showingCalendar = false
    @State private var banner: CopyBanner?
    /// A logged saved meal whose foods are open.
    @State private var openGroup: LoggedMealRef?

    struct LoggedMealRef: Hashable {
        let day: Date
        let id: UUID
    }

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
                   copy: copy, chooseCopyTarget: { copyingMeal = $0 }, saveMeal: { savingMeal = $0 },
                   openGroup: { openGroup = $0 }) {
                titleRow
                HStack(spacing: 6) {
                    WeekStrip(day: $day)
                    Rectangle().fill(Theme.hairline).frame(width: 1, height: 44)
                    StreakFlame()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) {
                if let banner {
                    UndoBanner(text: banner.text, undoIdentifier: "undoCopy") { undo(banner) }
                        .id(banner.id)
                }
            }
            // Outside the banner's inset, so the banner sits above the tab bar.
            .tabBarSpace()
            .navigationDestination(item: $openGroup) { ref in
                LoggedMealView(ref: ref, editing: $editing)
            }
            .sensoryFeedback(.success, trigger: banner?.id)
        }
        .sheet(item: $editing) { entry in
            Group {
                NavigationStack { EditEntryView(entry: entry) }
            }
            .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showingGoals) {
            Group {
                GoalsView()
            }
            .presentationBackground(Theme.background)
        }
        .sheet(isPresented: $showingCalendar) {
            Group {
                MonthCalendarView(selected: day) { picked in day = picked }
            }
            .presentationBackground(Theme.background)
        }
        .sheet(item: $savingMeal) { ref in
            Group {
                SaveMealView(from: ref)
            }
            .presentationBackground(Theme.background)
        }
        .sheet(item: $copyingMeal) { from in
            Group {
                CopyMealView(from: from) { copies, to in
                    copyingMeal = nil
                    copied(copies, to: to)
                }
            }
            .presentationBackground(Theme.background)
        }
    }

    /// "Today ▾" (opens the month calendar), a Today button on other days, and the profile button.
    private var titleRow: some View {
        HStack(spacing: 10) {
            Button { showingCalendar = true } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.largeTitle.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(Palette.white)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), open calendar")
            .accessibilityIdentifier("calendarButton")
            Spacer(minLength: 0)
            if !Calendar.current.isDateInToday(day) {
                Button("Today") { withAnimation(.snappy) { day = Calendar.current.startOfDay(for: .now) } }
                    .buttonStyle(.pill)
                    .accessibilityIdentifier("todayButton")
            }
            Button { showingGoals = true } label: {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(Palette.white)
                    .frame(width: 44, height: 44)
                    // The outline icon is mostly empty: make the whole frame tappable.
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Goals and settings")
            .accessibilityIdentifier("goalsButton")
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
private struct DayLog<Top: View>: View {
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
    var openGroup: (TodayView.LoggedMealRef) -> Void
    /// The title and week strip, scrolling with the list.
    let top: Top
    @AppStorage(Goals.proteinKey) private var proteinGoal = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!
    private var goals = GoalSettings()
    /// Calories burned on `day`, from Apple Health.
    @State private var burned: Burned?
    @State private var showingNutrients = false
    @AppStorage(Micronutrient.caffeineLimitKey) private var caffeineLimit = Micronutrient.defaultCaffeineLimit

    init(day: Date, addingTo: Binding<Meal?>, editing: Binding<LogEntry?>,
         copy: @escaping ([LogEntry], Date, Meal) -> Void, chooseCopyTarget: @escaping (TodayView.MealRef) -> Void,
         saveMeal: @escaping (TodayView.MealRef) -> Void, openGroup: @escaping (TodayView.LoggedMealRef) -> Void,
         @ViewBuilder top: () -> Top) {
        let cal = Calendar.current
        self.day = cal.startOfDay(for: day)
        _entries = Query(LogEntry.day(day))
        _previous = Query(LogEntry.day(cal.date(byAdding: .day, value: -1, to: day) ?? day))
        _addingTo = addingTo
        _editing = editing
        self.copy = copy
        self.chooseCopyTarget = chooseCopyTarget
        self.saveMeal = saveMeal
        self.openGroup = openGroup
        self.top = top()
    }

    private var dayBefore: Date { Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day }

    var body: some View {
        let total = entries.reduce(Nutrition.zero) { $0 + $1.nutrition }
        List {
            Section {
                top
                    .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
                let goal = goals.goal(burned)
                let scale = goals.macroScale(goal: goal)
                RingSummary(total: total, kcalGoal: goals.kcalGoal, goal: goal,
                            proteinGoal: (proteinGoal * scale).rounded(), carbsGoal: (carbsGoal * scale).rounded(),
                            fatGoal: (fatGoal * scale).rounded(),
                            burned: burned, mode: goals.mode)
                    .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 6, trailing: 0))
                let coverage = MicronutrientCoverage(entries.map(\.micros))
                NutrientsCard(highlights: NutrientSummary.highlights(total, coverage: coverage,
                                                                     caffeineLimit: caffeineLimit),
                              coverage: coverage) { showingNutrients = true }
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 10, trailing: 0))
                Text("Meals")
                    .font(.title2.bold())
                    .foregroundStyle(Palette.white)
                    .listRowInsets(EdgeInsets(top: 14, leading: 4, bottom: 0, trailing: 4))
                if entries.isEmpty {
                    Text(Calendar.current.isDateInToday(day) || day > .now
                         ? "Nothing logged yet. Tap + on a meal to start."
                         : "Nothing was logged this day.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                        .accessibilityIdentifier("today.empty")
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            ForEach(Meal.allCases) { meal in
                let items = entries.filter { $0.meal == meal }
                Section {
                    mealHeader(meal, items)
                    let rows = DiaryRow.rows(items)
                    ForEach(rows) { row in
                        switch row {
                        case .entry(let entry):
                            Button { editing = entry } label: { EntryRow(entry: entry) }
                                .buttonStyle(.plain)
                        case .group(let group):
                            Button {
                                openGroup(TodayView.LoggedMealRef(day: day, id: group.id))
                            } label: { LoggedMealRow(meal: group) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("loggedMeal")
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { rows[i].entries.forEach(context.delete) }
                    }
                    let before = previous.filter { $0.meal == meal }
                    if items.isEmpty, !before.isEmpty {
                        copyFromDayBeforeRow(meal, before)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Theme.hairline)
                // Flush with the summary above rather than inset like a card.
                .listRowInsets(EdgeInsets(top: 10, leading: 4, bottom: 10, trailing: 4))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(6)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .sheet(isPresented: $showingNutrients) {
            Group {
                NutrientsSheet(day: day)
            }
            .presentationBackground(Theme.background)
        }
        // A tap you can feel whenever food lands in the day, however it was logged.
        .sensoryFeedback(.success, trigger: entries.count) { old, new in new > old }
        .task(id: BurnedKey(start: day, health: goals.burnedKey)) {
            burned = await goals.burned(on: [day])[day]
        }
    }

    /// The meal's icon and name over "287 kcal ● 39g ● 6g ● 11g", the … menu and Log.
    private func mealHeader(_ meal: Meal, _ items: [LogEntry]) -> some View {
        HStack(spacing: 12) {
            Image(systemName: meal.icon)
                .font(.body)
                .foregroundStyle(Palette.gray)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(meal.title).font(.headline)
                if !items.isEmpty {
                    let total = items.reduce(Nutrition.zero) { $0 + $1.nutrition }
                    HStack(spacing: 8) {
                        Text("\(Int(total.kcal.rounded()).formatted()) kcal")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.snappy, value: total.kcal)
                        MacroChips(nutrition: total)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Spacer(minLength: 0)
            if !items.isEmpty { mealMenu(meal, items) }
            Button { addingTo = meal } label: {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Palette.white)
                    .frame(width: 32, height: 32)
                    .background(Theme.raised, in: Circle())
            }
                .buttonStyle(.plain)
                .accessibilityLabel("Log \(meal.title.lowercased())")
                .accessibilityIdentifier("log.\(meal.rawValue)")
        }
        .padding(.vertical, 2)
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
            Image(systemName: "ellipsis")
                .font(.body.weight(.bold))
                .foregroundStyle(Palette.gray)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(meal.title) options")
        .accessibilityIdentifier("mealMenu.\(meal.rawValue)")
    }
}

/// A saved meal logged as a whole: its name, how many foods, and their totals.
private struct LoggedMealRow: View {
    let meal: LoggedMeal

    var body: some View {
        let t = meal.total
        HStack(spacing: 12) {
            FoodIconStack(keys: meal.entries.map(\.icon), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(meal.name).font(.subheadline).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                }
                HStack(spacing: 10) {
                    Text(meal.entries.count == 1 ? "1 food" : "\(meal.entries.count) foods")
                        .font(.caption).foregroundStyle(.secondary)
                    MacroChips(nutrition: t)
                }
            }
            Spacer(minLength: 8)
            Text("\(Int(t.kcal.rounded()))")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .contentShape(Rectangle())
    }
}

/// The foods of a logged saved meal: tap to edit one, swipe to remove it, or split them into separate foods.
private struct LoggedMealView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var dayEntries: [LogEntry]
    let ref: TodayView.LoggedMealRef
    @Binding var editing: LogEntry?

    init(ref: TodayView.LoggedMealRef, editing: Binding<LogEntry?>) {
        self.ref = ref
        _dayEntries = Query(LogEntry.day(ref.day))
        _editing = editing
    }

    var body: some View {
        let items = dayEntries.filter { $0.groupID == ref.id }
        let total = items.reduce(Nutrition.zero) { $0 + $1.nutrition }
        List {
            Section {
                // The same one-line summary as a meal on Today.
                HStack(spacing: 10) {
                    Text("\(Int(total.kcal).formatted()) kcal").font(.headline).monospacedDigit()
                    MacroChips(nutrition: total)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
            .listRowBackground(Color.clear)
            Section {
                ForEach(items) { entry in
                    Button { editing = entry } label: { EntryRow(entry: entry) }
                        .buttonStyle(.plain)
                }
                .onDelete { offsets in
                    for i in offsets { context.delete(items[i]) }
                }
            } footer: {
                if let meal = items.first?.meal {
                    Text("Logged to \(meal.title.lowercased()) as one meal.")
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Theme.hairline)
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .tabBarSpace()
        .navigationTitle(items.first?.groupName ?? "Meal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Show as separate foods", systemImage: "square.split.2x1") {
                        for e in items { e.groupID = nil; e.groupName = nil }
                    }
                    Button("Delete meal", systemImage: "trash", role: .destructive) {
                        items.forEach(context.delete)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Meal options")
                .accessibilityIdentifier("loggedMeal.menu")
            }
        }
        .onChange(of: items.isEmpty) { _, empty in
            if empty { dismiss() }
        }
    }
}

private struct EntryRow: View {
    let entry: LogEntry

    var body: some View {
        HStack(spacing: 12) {
            FoodIconView(key: entry.icon, brand: entry.brand, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).font(.subheadline).lineLimit(1)
                HStack(spacing: 10) {
                    Text([entry.brand, entry.amountDescription].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        .layoutPriority(-1)
                    MacroChips(nutrition: entry.nutrition)
                }
            }
            Spacer(minLength: 8)
            Text("\(Int(entry.nutrition.kcal))")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
        }
        .contentShape(Rectangle())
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
    RootView().modelContainer(for: LogEntry.self, inMemory: true).environment(AppleHealth())
        .preferredColorScheme(.dark)
}
