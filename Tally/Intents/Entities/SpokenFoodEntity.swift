import AppIntents
import Foundation
import SwiftData

/// An amount and a food as one thing to say: "5 eggs" in "Log 5 eggs into Tally". A Siri phrase holds one value from
/// a list the app gives it, so the list has the amounts in it: your foods first, then everyday ones.
struct SpokenFoodEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Food and Amount")
    static let defaultQuery = SpokenFoodQuery()

    /// What's said: "5 eggs", "2 slices of toast", "banana".
    let text: String
    /// The food meant, when it's one of yours; otherwise `text` is looked up.
    var sourceID: String?
    /// Other ways to say it: "five eggs", "an egg".
    var synonyms: [String] = []

    var id: String { sourceID.map { "\(text)\n\($0)" } ?? text }

    init(text: String, sourceID: String? = nil, synonyms: [String] = []) {
        self.text = text
        self.sourceID = sourceID
        self.synonyms = synonyms
    }

    init(id: String) {
        let parts = id.split(separator: "\n", maxSplits: 1).map(String.init)
        self.init(text: parts.first ?? id, sourceID: parts.count > 1 ? parts[1] : nil)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(text)", synonyms: synonyms.map { "\($0)" })
    }
}

struct SpokenFoodQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SpokenFoodEntity] {
        identifiers.map(SpokenFoodEntity.init(id:))
    }

    /// Anything else said or typed is taken as it is; the intent looks it up and checks first when it isn't sure.
    func entities(matching string: String) async throws -> [SpokenFoodEntity] {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let known = try await suggestedEntities().first {
            ([$0.text] + $0.synonyms).contains { $0.caseInsensitiveCompare(text) == .orderedSame }
        }
        return [known ?? SpokenFoodEntity(text: text)]
    }

    @MainActor
    func suggestedEntities() async throws -> [SpokenFoodEntity] {
        let actions = IntentEnvironment.actions()
        return SpokenFoods.all(yours: FoodLookup.suggested(context: actions.context, meal: actions.currentMeal,
                                                           now: actions.now(), limit: SpokenFoods.maxYours))
    }
}

/// The amounts and foods Siri knows. iOS allows about 1,000 phrases with every value filled in, so the list is short.
enum SpokenFoods {
    static let limit = 240
    static let maxYours = 25

    /// How a food is counted: "egg"/"eggs", "slice of toast"/"slices of toast".
    struct Counted: Equatable {
        var one: String
        var many: String
        var upTo: Int
        /// The food meant, so "butter" is never the peanut butter you logged yesterday.
        var sourceID: String?
    }

    static let everyday: [Counted] = [
        .init(one: "egg", many: "eggs", upTo: 12, sourceID: "fndds:2707152"),
        .init(one: "banana", many: "bananas", upTo: 3, sourceID: "fndds:2709224"),
        .init(one: "apple", many: "apples", upTo: 3, sourceID: "fndds:2709215"),
        .init(one: "orange", many: "oranges", upTo: 3, sourceID: "fndds:2709171"),
        .init(one: "slice of toast", many: "slices of toast", upTo: 4, sourceID: "fndds:2707599"),
        .init(one: "slice of bread", many: "slices of bread", upTo: 4, sourceID: "fndds:2707598"),
        .init(one: "slice of bacon", many: "slices of bacon", upTo: 6, sourceID: "fndds:2705885"),
        .init(one: "slice of pizza", many: "slices of pizza", upTo: 5, sourceID: "fndds:2708614"),
        .init(one: "cup of coffee", many: "cups of coffee", upTo: 4, sourceID: "fndds:2710375"),
        .init(one: "cup of milk", many: "cups of milk", upTo: 3, sourceID: "fndds:2705385"),
        .init(one: "cup of rice", many: "cups of rice", upTo: 3, sourceID: "fndds:2708409"),
        .init(one: "cup of oatmeal", many: "cups of oatmeal", upTo: 2, sourceID: "fndds:2708381"),
        .init(one: "bagel", many: "bagels", upTo: 2, sourceID: "fndds:2707684"),
        .init(one: "pancake", many: "pancakes", upTo: 5, sourceID: "sr:175009"),
        .init(one: "avocado", many: "avocados", upTo: 2, sourceID: "fndds:2709223"),
        .init(one: "hot dog", many: "hot dogs", upTo: 3, sourceID: "foundation:323121"),
        .init(one: "tablespoon of peanut butter", many: "tablespoons of peanut butter", upTo: 4, sourceID: "fndds:2707537"),
        .init(one: "tablespoon of butter", many: "tablespoons of butter", upTo: 3, sourceID: "sr:173430"),
    ]

    static func all(yours: [FoodSummary]) -> [SpokenFoodEntity] {
        var seen = Set<String>()
        var list: [SpokenFoodEntity] = []
        func add(_ new: [SpokenFoodEntity]) {
            for e in new where list.count < limit && seen.insert(e.text).inserted { list.append(e) }
        }
        for food in yours { add(values(food)) }
        for food in everyday { add(values(food, sourceID: food.sourceID)) }
        return list
    }

    /// "egg" (also "an egg", "1 egg", "one egg"), "2 eggs" (also "two eggs"), …
    static func values(_ food: Counted, sourceID: String? = nil) -> [SpokenFoodEntity] {
        let article = food.one.first.map { "aeiou".contains($0) } == true ? "an" : "a"
        let one = SpokenFoodEntity(text: food.one, sourceID: sourceID,
                                   synonyms: ["\(article) \(food.one)", "1 \(food.one)", "one \(food.one)"])
        guard food.upTo > 1 else { return [one] }
        return [one] + (2...food.upTo).map { n in
            SpokenFoodEntity(text: "\(n) \(food.many)", sourceID: sourceID, synonyms: ["\(words[n]) \(food.many)"])
        }
    }

    /// Your food by its everyday name, then in amounts that make sense for its serving: "2 apples", "2 cups of rice".
    static func values(_ food: FoodSummary) -> [SpokenFoodEntity] {
        let name = everydayName(food.name)
        guard !name.isEmpty else { return [] }
        let plain = SpokenFoodEntity(text: name, sourceID: food.sourceID, synonyms: ["a \(name)", "an \(name)", "my \(name)"])
        guard let label = food.defaultPortion?.label.lowercased() else { return [plain] }
        let parts = label.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
        guard parts.count > 1, MealParser.number(parts[0]) != nil else { return [plain] }
        let unit = MealParser.units[parts[1]] ?? parts[1]
        if let many = measured[unit] {
            return [plain] + values(Counted(one: "\(unit) of \(name)", many: "\(many) of \(name)", upTo: 4),
                                    sourceID: food.sourceID)
        }
        guard !["g", "oz", "ml", "lb", "kg", "fl oz", "tbsp", "tsp"].contains(unit) else { return [plain] }
        let (one, many) = forms(name)
        return [plain] + values(Counted(one: one, many: many, upTo: 6), sourceID: food.sourceID)
            .filter { $0.text != name }
    }

    /// "Apple, raw" → "apple"; "Egg, whole, cooked" → "egg"; "Greek yogurt (plain)" → "greek yogurt".
    static func everydayName(_ name: String) -> String {
        let head = name.split(whereSeparator: { ",(".contains($0) }).first.map(String.init) ?? name
        return MealParser.normalize(head).trimmingCharacters(in: .whitespaces)
    }

    /// The name for one and for several: "egg"/"eggs", "cherry"/"cherries". A plural name works for both ways.
    static func forms(_ name: String) -> (one: String, many: String) {
        var parts = name.split(separator: " ").map(String.init)
        guard let last = parts.popLast() else { return (name, name) }
        let one = FoodSearch.singular(last)
        func joined(_ word: String) -> String { (parts + [word]).joined(separator: " ") }
        if one != last { return (joined(one), name) }
        if last.hasSuffix("y"), let before = last.dropLast().last, !"aeiou".contains(before) {
            return (name, joined(last.dropLast() + "ies"))
        }
        if ["s", "x", "ch", "sh", "tato", "mato"].contains(where: last.hasSuffix) { return (name, joined(last + "es")) }
        return (name, joined(last + "s"))
    }

    private static let measured = ["cup": "cups", "slice": "slices", "piece": "pieces", "scoop": "scoops",
                                   "bowl": "bowls", "glass": "glasses", "can": "cans", "bottle": "bottles"]
    private static let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                                "eleven", "twelve"]
}
