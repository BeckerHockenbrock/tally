import SwiftUI
import SwiftData
import WidgetKit

/// Keeps the widgets' data current and brings in what they logged:
/// - foods logged from the Quick log widget go into the diary when the app opens or comes to the front;
/// - today's totals and goals (`WidgetSnapshot`) and the last 7 days (`WeekSnapshot`), whenever they change,
///   including a goal from Apple Health;
/// - the Quick log lists (`QuickLists`), when the app opens and when it goes to the background.
struct WidgetDriver: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var context
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        SnapshotWriter(day: day)
            .id(day)
            .onAppear {
                WidgetSync.importPending(into: context)
                WidgetSync.saveQuickLists(context)
            }
            .onChange(of: phase) { _, new in
                switch new {
                case .active:
                    WidgetSync.importPending(into: context)
                    day = Calendar.current.startOfDay(for: .now)
                case .background:
                    WidgetSync.saveQuickLists(context)
                default: break
                }
            }
    }
}

@MainActor
enum WidgetSync {
    /// Puts foods logged from the widget into the diary, then drops them from the queue.
    static func importPending(into context: ModelContext, defaults: UserDefaults = AppGroup.defaults) {
        let pending = QuickLog.pending(in: defaults)
        guard !pending.isEmpty else { return }
        let lastAdded = QuickLog.lastAdded(in: defaults)
        var batches: [UUID: [LogEntry]] = [:]
        var order: [UUID] = []
        for log in pending {
            let entry = LogEntry(quick: log.entry, date: log.date, meal: log.meal)
            context.insert(entry)
            if batches[log.batch] == nil { order.append(log.batch) }
            batches[log.batch, default: []].append(entry)
        }
        do {
            try context.save()
            QuickLog.finished(Set(pending.map(\.id)), defaults: defaults)
        } catch {
            print("WidgetSync: couldn't save widget logs: \(error)")
            return
        }
        // The newest widget tap becomes the last log, so "undo my last log" reaches it.
        if let newest = order.last, let entries = batches[newest] {
            let name = lastAdded.flatMap { $0.batch == newest ? $0.name : nil }
                ?? (entries.count == 1 ? entries[0].name : "\(entries.count) foods")
            DiaryActions(context: context).recordLogged(entries, name: name)
        }
    }

    static func saveQuickLists(_ context: ModelContext, now: Date = .now, defaults: UserDefaults = AppGroup.defaults) {
        let start = now.addingTimeInterval(-FoodUsage.window)
        let entries = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date >= start }))) ?? []
        let meals = (try? context.fetch(FetchDescriptor<SavedMeal>())) ?? []
        if quickLists(entries: entries, savedMeals: meals, now: now).save(to: defaults) {
            WidgetCenter.shared.reloadTimelines(ofKind: QuickLists.kind)
        }
    }

    /// For each meal: saved meals usually had then (up to 2), then the foods you usually have then, then
    /// other recent foods, up to 4. Foods log last time's amount with last time's numbers, like "+" in Add Food.
    static func quickLists(entries: [LogEntry], savedMeals: [SavedMeal], now: Date = .now) -> QuickLists {
        let usage = FoodUsage(entries.compactMap(\.use), now: now)
        var latest: [String: LogEntry] = [:]
        for e in entries {
            guard let id = e.foodSourceID else { continue }
            if let seen = latest[id], seen.date >= e.date { continue }
            latest[id] = e
        }
        var byMeal: [String: [QuickItem]] = [:]
        for meal in Meal.allCases {
            var items = SavedMeals.sorted(savedMeals, for: meal)
                .filter { $0.meal == meal && !$0.items.isEmpty }
                .prefix(2)
                .map { m in
                    QuickItem(id: "meal:\(m.id.uuidString)", name: m.name,
                              detail: m.items.count == 1 ? "1 item" : "\(m.items.count) items",
                              entries: m.items.map(QuickEntry.init))
                }
            let usual = usage.recents(for: meal, limit: QuickLists.perMeal)
            let others = usage.recents(excluding: Set(usual.map(\.sourceID)), limit: QuickLists.perMeal)
            for use in usual + others where items.count < QuickLists.perMeal {
                guard let entry = latest[use.sourceID] else { continue }
                items.append(QuickItem(id: "food:\(use.sourceID)", name: entry.name, detail: entry.amountDescription,
                                       entries: [QuickEntry(entry)]))
            }
            byMeal[meal.rawValue] = items
        }
        return QuickLists(byMeal: byMeal)
    }
}

extension QuickEntry {
    init(_ e: LogEntry) {
        self.init(foodSourceID: e.foodSourceID, name: e.name, brand: e.brand, quantity: e.quantity,
                  unitLabel: e.unitLabel, grams: e.grams, kcal: e.nutrition.kcal, protein: e.nutrition.protein,
                  carbs: e.nutrition.carbs, fat: e.nutrition.fat, fiber: e.fiber, sugar: e.sugar, sodium: e.sodium)
    }

    init(_ item: SavedMeal.Item) {
        self.init(foodSourceID: item.foodSourceID, name: item.name, brand: item.brand, quantity: item.quantity,
                  unitLabel: item.unitLabel, grams: item.grams, kcal: item.nutrition.kcal,
                  protein: item.nutrition.protein, carbs: item.nutrition.carbs, fat: item.nutrition.fat,
                  fiber: item.fiber, sugar: item.sugar, sodium: item.sodium)
    }
}

extension LogEntry {
    /// A food logged from the Quick log widget, with the numbers it was offered with.
    convenience init(quick e: QuickEntry, date: Date, meal: Meal) {
        let n = Nutrition(kcal: e.kcal, protein: e.protein, carbs: e.carbs, fat: e.fat,
                          fiber: e.fiber, sugar: e.sugar, sodium: e.sodium)
        self.init(date: date, meal: meal, quickAdd: e.name, nutrition: n)
        foodSourceID = e.foodSourceID
        brand = e.brand
        quantity = e.quantity
        unitLabel = e.unitLabel
        grams = e.grams
    }
}

/// Writes today's and the week's numbers for the widgets.
private struct SnapshotWriter: View {
    let day: Date
    /// The 7 days ending today.
    @Query private var entries: [LogEntry]
    @AppStorage(Goals.proteinKey) private var proteinGoal = Goals.defaults[Goals.proteinKey]!
    @AppStorage(Goals.carbsKey) private var carbsGoal = Goals.defaults[Goals.carbsKey]!
    @AppStorage(Goals.fatKey) private var fatGoal = Goals.defaults[Goals.fatKey]!
    private var goals = GoalSettings()
    /// Calories burned on each of the 7 days; nil until Health has answered, so a goal from Health isn't written early.
    @State private var burned: [Date: Burned]?

    init(day: Date) {
        self.day = day
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -(WeekSnapshot.length - 1), to: day) ?? day
        let end = cal.date(byAdding: .day, value: 1, to: day) ?? day
        _entries = Query(filter: #Predicate<LogEntry> { $0.date >= start && $0.date < end })
    }

    private var days: [Date] {
        (0..<WeekSnapshot.length).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: day) }
    }

    var body: some View {
        Color.clear
            .task(id: goals.burnedKey) {
                burned = await goals.burned(on: days)
            }
            .onChange(of: snapshots, initial: true) { _, new in
                guard let new else { return }
                if new.today.save() {
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
                    WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.macrosKind)
                }
                if new.week.save() { WidgetCenter.shared.reloadTimelines(ofKind: WeekSnapshot.kind) }
                // Quick log shows calories left too.
                WidgetCenter.shared.reloadTimelines(ofKind: QuickLists.kind)
            }
    }

    private struct Snapshots: Equatable {
        let today: WidgetSnapshot
        let week: WeekSnapshot
    }

    private var snapshots: Snapshots? {
        guard let burned else { return nil }
        let totals = DiaryStats.totals(entries)
        let total = totals[day]?.total ?? .zero
        let goal = goals.goal(burned[day])
        // A new day has no activity yet: with Health's goals that's the resting calories alone.
        let next = goals.goal(burned[day].map { Burned(active: nil, resting: $0.resting) })
        let today = WidgetSnapshot(
            day: day,
            kcal: total.kcal.rounded(),
            eaten: .init(protein: total.protein.rounded(), carbs: total.carbs.rounded(), fat: total.fat.rounded()),
            kcalGoal: goal.rounded(), macroGoals: macroGoals(for: goal),
            nextKcalGoal: next.rounded(), nextMacroGoals: macroGoals(for: next))
        let week = WeekSnapshot(days: days.map { d in
            let t = totals[d]
            return .init(day: d, kcal: (t?.total.kcal ?? 0).rounded(), goal: goals.goal(burned[d]).rounded(),
                         logged: t?.isLogged ?? false)
        }, nextGoal: next.rounded())
        return Snapshots(today: today, week: week)
    }

    /// Same as Today: macros set as % of calories follow the day's goal.
    private func macroGoals(for goal: Double) -> WidgetSnapshot.Macros {
        let scale = goals.macroScale(goal: goal)
        return .init(protein: (proteinGoal * scale).rounded(), carbs: (carbsGoal * scale).rounded(),
                     fat: (fatGoal * scale).rounded())
    }
}
