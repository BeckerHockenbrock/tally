import AppIntents
import Foundation

/// A meal as Siri and Shortcuts name it ("breakfast", "lunch", "dinner", "snack" or "snacks").
enum MealSlot: String, AppEnum {
    case breakfast, lunch, dinner, snacks

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Meal"
    static let caseDisplayRepresentations: [MealSlot: DisplayRepresentation] = [
        .breakfast: DisplayRepresentation(title: "Breakfast"),
        .lunch: DisplayRepresentation(title: "Lunch"),
        .dinner: DisplayRepresentation(title: "Dinner", synonyms: ["supper"]),
        .snacks: DisplayRepresentation(title: "Snacks", synonyms: ["snack", "a snack"]),
    ]

    init(_ meal: Meal) { self = MealSlot(rawValue: meal.rawValue)! }
    var meal: Meal { Meal(rawValue: rawValue)! }
}

extension Optional where Wrapped == MealSlot {
    /// The meal named, or the one for the time of day, as Add Food picks it.
    func meal(at now: Date, calendar: Calendar = .current) -> Meal {
        self?.meal ?? Meal.current(at: now, calendar: calendar)
    }
}
