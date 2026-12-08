import Foundation

/// One logged food's numbers, as the Quick log widget logs it again. Same fields as a saved meal's item.
struct QuickEntry: Codable, Hashable, Sendable {
    var foodSourceID: String?
    var name: String
    var brand: String?
    var quantity: Double
    var unitLabel: String
    var grams: Double
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var fiber: Double?
    var sugar: Double?
    var sodium: Double?
}

/// A food (last time's amount) or a saved meal that the Quick log widget logs in one tap.
struct QuickItem: Codable, Hashable, Sendable, Identifiable {
    /// "food:<sourceID>" or "meal:<uuid>".
    var id: String
    var name: String
    /// "2 × 1 serving" or "3 items".
    var detail: String
    var entries: [QuickEntry]

    var kcal: Double { entries.reduce(0) { $0 + $1.kcal } }
    var isMeal: Bool { id.hasPrefix("meal:") }
}

/// What the Quick log widget offers at each meal. The app works these out (it has the diary and its usage)
/// and saves them whenever it goes to the background.
struct QuickLists: Codable, Equatable, Sendable {
    /// Keyed by `Meal.rawValue`.
    var byMeal: [String: [QuickItem]]

    static let key = "widget.quickLists"
    static let kind = "QuickLog"
    static let perMeal = 4

    func items(for meal: Meal) -> [QuickItem] { byMeal[meal.rawValue] ?? [] }

    /// The item with `id`, preferring `meal`'s list (the same food can be on several with different amounts).
    func item(id: String, preferring meal: Meal) -> QuickItem? {
        items(for: meal).first { $0.id == id }
            ?? Meal.allCases.lazy.compactMap { items(for: $0).first { $0.id == id } }.first
    }

    static func load(from defaults: UserDefaults = AppGroup.defaults) -> QuickLists {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(QuickLists.self, from: $0) } ?? QuickLists(byMeal: [:])
    }

    @discardableResult
    func save(to defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard Self.load(from: defaults) != self, let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }

    static let sample = QuickLists(byMeal: Dictionary(uniqueKeysWithValues: Meal.allCases.map { meal in
        (meal.rawValue, [
            QuickItem(id: "food:a", name: "Greek yogurt", detail: "1 container", entries: [.sample(150)]),
            QuickItem(id: "meal:b", name: "Chicken bowl", detail: "4 items", entries: [.sample(640)]),
            QuickItem(id: "food:c", name: "Banana", detail: "1 medium", entries: [.sample(105)]),
            QuickItem(id: "food:d", name: "Whole milk", detail: "1 cup", entries: [.sample(150)]),
        ])
    }))
}

extension QuickEntry {
    static func sample(_ kcal: Double) -> QuickEntry {
        QuickEntry(name: "", quantity: 1, unitLabel: "", grams: 0, kcal: kcal, protein: 0, carbs: 0, fat: 0)
    }
}

/// A food the widget logged, waiting for the app to put it in the diary (it does when it next opens).
/// The widget doesn't write the diary itself, so two processes never write the database at once.
struct PendingLog: Codable, Hashable, Sendable, Identifiable {
    var id = UUID()
    /// Everything logged by one tap, so Undo removes a whole saved meal.
    var batch: UUID
    var date: Date
    var meal: Meal
    var entry: QuickEntry
}

/// The widget's last one-tap log, shown as "Added … · Undo" until the app picks it up or a few minutes pass.
struct LastAdded: Codable, Hashable, Sendable {
    var batch: UUID
    var name: String
    var date: Date

    static let shownFor: TimeInterval = 10 * 60
}

/// The widget side of the Quick log: the queue of foods logged from the widget, and keeping the
/// Calories left numbers in step until the app takes over.
enum QuickLog {
    static let pendingKey = "widget.pending"
    static let lastAddedKey = "widget.lastAdded"

    static func pending(in defaults: UserDefaults = AppGroup.defaults) -> [PendingLog] {
        defaults.data(forKey: pendingKey).flatMap { try? JSONDecoder().decode([PendingLog].self, from: $0) } ?? []
    }

    private static func setPending(_ logs: [PendingLog], in defaults: UserDefaults) {
        if logs.isEmpty {
            defaults.removeObject(forKey: pendingKey)
        } else if let data = try? JSONEncoder().encode(logs) {
            defaults.set(data, forKey: pendingKey)
        }
    }

    static func lastAdded(in defaults: UserDefaults = AppGroup.defaults) -> LastAdded? {
        defaults.data(forKey: lastAddedKey).flatMap { try? JSONDecoder().decode(LastAdded.self, from: $0) }
    }

    /// The last add while it can still be undone: shown for a few minutes and only while still queued.
    static func undoable(at date: Date = .now, in defaults: UserDefaults = AppGroup.defaults) -> LastAdded? {
        guard let last = lastAdded(in: defaults), date.timeIntervalSince(last.date) < LastAdded.shownFor,
              pending(in: defaults).contains(where: { $0.batch == last.batch }) else { return nil }
        return last
    }

    /// Queues `item` for the current meal and adds it to today's numbers. Returns false if it's gone.
    @discardableResult
    static func log(itemID: String, now: Date = .now, calendar: Calendar = .current,
                    defaults: UserDefaults = AppGroup.defaults) -> Bool {
        let meal = Meal.current(at: now, calendar: calendar)
        guard let item = QuickLists.load(from: defaults).item(id: itemID, preferring: meal), !item.entries.isEmpty
        else { return false }
        let batch = UUID()
        // A second apart, so a saved meal's foods stay in order in the diary.
        let logs = item.entries.enumerated().map { i, entry in
            PendingLog(batch: batch, date: now.addingTimeInterval(Double(i)), meal: meal, entry: entry)
        }
        setPending(pending(in: defaults) + logs, in: defaults)
        adjustToday(by: logs, sign: 1, now: now, calendar: calendar, defaults: defaults)
        if let data = try? JSONEncoder().encode(LastAdded(batch: batch, name: item.name, date: now)) {
            defaults.set(data, forKey: lastAddedKey)
        }
        return true
    }

    /// Takes back a widget log the app hasn't picked up yet.
    @discardableResult
    static func undo(batch: UUID, now: Date = .now, calendar: Calendar = .current,
                     defaults: UserDefaults = AppGroup.defaults) -> Bool {
        let all = pending(in: defaults)
        let removed = all.filter { $0.batch == batch }
        guard !removed.isEmpty else { return false }
        setPending(all.filter { $0.batch != batch }, in: defaults)
        adjustToday(by: removed, sign: -1, now: now, calendar: calendar, defaults: defaults)
        if lastAdded(in: defaults)?.batch == batch { defaults.removeObject(forKey: lastAddedKey) }
        return true
    }

    /// The app has put these in the diary: drop them from the queue (and the Undo with them).
    static func finished(_ ids: Set<UUID>, defaults: UserDefaults = AppGroup.defaults) {
        setPending(pending(in: defaults).filter { !ids.contains($0.id) }, in: defaults)
        defaults.removeObject(forKey: lastAddedKey)
    }

    private static func adjustToday(by logs: [PendingLog], sign: Double, now: Date, calendar: Calendar,
                                    defaults: UserDefaults) {
        var today = (WidgetSnapshot.load(from: defaults) ?? .empty(on: now, calendar: calendar)).on(now, calendar: calendar)
        for log in logs where calendar.isDate(log.date, inSameDayAs: today.day) {
            today.kcal = max(0, today.kcal + sign * log.entry.kcal).rounded()
            today.eaten.protein = max(0, today.eaten.protein + sign * log.entry.protein).rounded()
            today.eaten.carbs = max(0, today.eaten.carbs + sign * log.entry.carbs).rounded()
            today.eaten.fat = max(0, today.eaten.fat + sign * log.entry.fat).rounded()
        }
        today.save(to: defaults)
    }
}
