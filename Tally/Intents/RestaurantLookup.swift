import CoreGraphics
import CoreLocation
import Foundation
import FoundationModels
import SwiftData
import os

/// A restaurant Tally has no menu for, looked up when you name it: Apple Maps finds it, and its own website has the menu.
struct RestaurantVisit: Sendable {
    var restaurant: Restaurant
    var pages: [RestaurantMenu.Page]

    /// Every dish its nutrition guide lists.
    var rows: [NutritionTable.Row] { pages.flatMap { NutritionTable.rows(in: $0.lines) } }
}

/// What's known about an estimated dish, to show with it.
struct DishSource: Hashable, Sendable {
    /// The restaurant as Maps names it, else as said.
    var restaurant: String
    var address: String?
    /// The menu page it was found on, else the restaurant's website.
    var link: URL?
    /// Found in Maps.
    var located: Bool
    /// The menu's words about the dish. nil when it wasn't found there.
    var menu: String?
    /// The plain dish it was compared as, when that isn't its own name: "cinnamon roll".
    var comparedAs: String?
    var estimate: SimilarDishes.Estimate
}

/// Where a restaurant's own numbers came from.
struct PublishedSource: Hashable, Sendable {
    var restaurant: String
    var address: String?
    /// The nutrition guide.
    var link: URL
    /// What you pick with the dish, which isn't counted unless you say it.
    var choices: [NutritionTable.Choice] = []
}

/// Fills in foods from restaurants outside Tally's database, for the coach and Siri.
@MainActor
enum RestaurantLookup {
    private static let log = Logger(subsystem: "com.tally", category: "restaurant")
    /// Places looked up since Tally opened, so a second dish there is quick.
    private static var visits: [String: RestaurantVisit] = [:]

    private static var underway: [String: Task<RestaurantVisit?, Never>] = [:]

    static func visit(_ place: String) async -> RestaurantVisit? {
        let key = ChainNames.key(place)
        if let known = visits[key] { return known }
        // The coach starts this early, while the sentence is still being understood.
        let task = underway[key] ?? Task { await look(place, key: key) }
        underway[key] = task
        defer { underway[key] = nil }
        return await task.value
    }

    private static func look(_ place: String, key: String) async -> RestaurantVisit? {
        guard let restaurant = await RestaurantFinder.find(place, near: namesCity(place) ? nil : await Whereabouts.current()) else { return nil }
        var pages: [RestaurantMenu.Page] = []
        if let site = restaurant.website {
            pages = await RestaurantMenu.read(site)
            // Some sites only answer a browser.
            if pages.isEmpty { pages = await RenderedPage.site(site) }
        }
        let visit = RestaurantVisit(restaurant: restaurant, pages: pages)
        if !pages.isEmpty { visits[key] = visit }
        log.info("Found \(restaurant.name): \(pages.count) pages")
        return visit
    }

    /// Whether the place's own nutrition guide lists every food here, so there's nothing left to work out.
    static func knows(_ spoken: SpokenMeal, limit: Duration) async -> Bool {
        let places = Set(spoken.items.map(\.place))
        guard places.count == 1, let place = places.first ?? nil, !place.isChain,
              let visit = await first(within: limit, { await IntentEnvironment.visitRestaurant(place.name) }) ?? nil else { return false }
        let rows = visit.rows
        return spoken.items.allSatisfy { $0.unit == nil && NutritionTable.find($0, in: rows) != nil }
    }

    /// `result` with the foods from unknown restaurants looked up. After `limit` it stays as it was.
    static func fill(_ result: MealResolver.Result, spoken: SpokenMeal, limit: Duration, find: (@MainActor (String) async -> RestaurantVisit?)? = nil) async -> MealResolver.Result {
        let find = find ?? IntentEnvironment.visitRestaurant
        let places = Set(spoken.items.compactMap(\.place).filter { !$0.isChain })
        guard !places.isEmpty else { return result }
        return await first(within: limit) {
            var result = result
            for place in places {
                guard !Task.isCancelled else { break }
                await fill(&result, at: place, spoken: spoken, find: find)
            }
            // In the order said.
            func place(_ food: ResolvedFood) -> Int { spoken.items.firstIndex { $0 == food.said } ?? .max }
            result.found = result.found.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
            return result
        } ?? result
    }

    private static func fill(_ result: inout MealResolver.Result, at place: SpokenPlace, spoken: SpokenMeal,
                             find: @MainActor (String) async -> RestaurantVisit?) async {
        // Already one of your foods from there: nothing to look up.
        let guesses = result.found.indices.filter { i in
            guard let said = result.found[i].said, said.place == place else { return false }
            if case .noMenu = result.found[i].origin { return true }
            // One of yours, but with (or without) what was left out this time.
            return result.found[i].name.contains(", no ") == said.without.isEmpty
        }
        let missing = spoken.items.filter { $0.place == place && result.missing.contains($0.name) }
        guard !guesses.isEmpty || !missing.isEmpty else { return }
        var visit = await find(place.name)
        for i in guesses {
            guard let said = result.found[i].said else { continue }
            if var food = await dish(said, at: place, visit: &visit), said == spoken.items.first || !isPlainer(result.found[i], than: food) {
                food.alternatives = [result.found[i].food.summary] + result.found[i].alternatives.prefix(3)
                result.found[i] = food
            } else if said.quantity == nil, said.unit == nil, result.found[i].portion.label.hasPrefix("1 cup") {
                // A bowl at a restaurant is about two cups.
                result.found[i].quantity = 2
            }
        }
        for said in missing {
            guard let food = await dish(said, at: place, visit: &visit) else { continue }
            result.found.append(food)
            result.missing.removeAll { $0 == said.name }
        }
    }

    /// An extra like syrup that's not on any menu is just syrup, not whatever dish it resembles.
    private static func isPlainer(_ typical: ResolvedFood, than estimate: ResolvedFood) -> Bool {
        guard case .estimated(let source) = estimate.origin, source.menu == nil, source.comparedAs != nil, let said = estimate.said else { return false }
        return Set(NutritionTable.canonical(said.name)).isSubset(of: NutritionTable.canonical(typical.name))
    }

    /// "joe's pizza in new york" says where, so there's no need to know where you are.
    nonisolated static func namesCity(_ place: String) -> Bool {
        let words = FoodSearch.tokens(place)
        return words.firstIndex(of: "in").map { $0 > 0 && $0 < words.count - 1 } ?? false
    }

    // MARK: One dish

    /// An amount with a unit ("2 slices", "6 oz") is better answered by a plain food than by a whole dish.
    private static func dish(_ said: SpokenItem, at place: SpokenPlace, visit: inout RestaurantVisit?) async -> ResolvedFood? {
        guard said.unit == nil || ["serving", "plate", "bowl", "order"].contains(said.unit!) else { return nil }
        if let visit, let food = published(said, in: visit) { return food }
        let called = said.phrase ?? said.name
        var found = visit.flatMap { visit in
            RestaurantMenu.dish(called, in: visit.pages) ?? RestaurantMenu.dish(said.name, in: visit.pages)
        }
        if found == nil, let now = visit, let page = await rendered(now) {
            visit?.pages.append(page)
            visits[ChainNames.key(place.name)] = visit
            if let visit, let food = published(said, in: visit) { return food }
            found = RestaurantMenu.dish(called, in: [page]) ?? RestaurantMenu.dish(said.name, in: [page])
        }
        let title = found?.name ?? called
        let photo = await RestaurantMenu.photo(of: title, in: visit?.pages ?? [])

        // By name first; when no restaurant has one by that name, by what kind of dish it is.
        var estimate = [title, said.name].compactMap { SimilarDishes.shared.estimate($0) }.max { $0.closeness < $1.closeness }
        var comparedAs: String?
        if (estimate?.closeness ?? 0) < 0.6 {
            let menu = found?.text
            // A slow model shouldn't cost the estimate its own name already gives.
            let names = await first(within: .seconds(estimate == nil ? 12 : 6)) { await DishNames.plain(title, menu: menu, photo: photo) } ?? []
            for name in names {
                if let other = SimilarDishes.shared.estimate(name), other.closeness > (estimate?.closeness ?? 0) + 0.1 {
                    estimate = other
                    comparedAs = name
                }
            }
        }
        guard let estimate else { return nil }

        let restaurant = visit?.restaurant.name ?? place.name.capitalized
        var food = CustomFood()
        food.name = found == nil ? called.prefix(1).uppercased() + called.dropFirst() : title
        food.brand = restaurant
        food.kcal = estimate.kcal.rounded()
        food.protein = estimate.protein.rounded()
        food.carbs = estimate.carbs.rounded()
        food.fat = estimate.fat.rounded()
        guard let detail = food.detail(sourceID: CustomFood.newSourceID()), let portion = detail.portions.first else { return nil }
        FoodLibrary.hold(detail)
        let source = DishSource(restaurant: restaurant, address: visit?.restaurant.address,
                                link: found?.page ?? visit?.restaurant.website, located: visit != nil, menu: found?.text,
                                comparedAs: comparedAs, estimate: estimate)
        return ResolvedFood(food: detail, quantity: servings(said), portion: portion, clear: false, origin: .estimated(source),
                            said: said, photo: photo, leftIn: said.without)
    }

    /// The dish with the restaurant's own numbers, less anything it comes with that wasn't eaten.
    static func published(_ said: SpokenItem, in visit: RestaurantVisit) -> ResolvedFood? {
        for page in visit.pages {
            let rows = NutritionTable.rows(in: page.lines)
            guard let match = NutritionTable.find(said, in: rows) else { continue }
            var row = match.row
            var off: [String] = [], leftIn: [String] = []
            for food in said.without {
                if let less = NutritionTable.take(food, off: row, in: rows) {
                    row = less
                    off.append(food)
                } else if NutritionTable.includes(food, row) {
                    leftIn.append(food)
                }
            }
            var food = CustomFood()
            food.name = row.name + (off.isEmpty ? "" : ", no " + off.joined(separator: " or "))
            food.brand = visit.restaurant.name
            if let count = row.count, count > 1 { food.servingLabel = "\(Int(count)) \(row.name.lowercased())" }
            food.kcal = row.kcal
            food.protein = row.protein
            food.carbs = row.carbs
            food.fat = row.fat
            food.saturatedFat = row.saturatedFat
            food.cholesterol = row.cholesterol
            food.sodium = row.sodium
            food.fiber = row.fiber
            food.sugar = row.sugar
            guard let detail = food.detail(sourceID: CustomFood.newSourceID()), let portion = detail.portions.first else { return nil }
            FoodLibrary.hold(detail)
            return ResolvedFood(food: detail, quantity: match.quantity, portion: portion, clear: match.exact && leftIn.isEmpty,
                                origin: .published(PublishedSource(restaurant: visit.restaurant.name, address: visit.restaurant.address,
                                                                   link: page.url, choices: row.choices)),
                                said: said, leftIn: leftIn)
        }
        return nil
    }

    /// Foods a serving has several of: "3 tacos" is one order, not three.
    private static let counted: Set<String> = [
        "taco", "wing", "slider", "pancake", "roll", "dumpling", "oyster", "shrimp", "rib", "slice", "piece", "nugget", "tender",
        "meatball", "gyoza", "potsticker", "scallop", "empanada", "enchilada", "tamale", "crepe", "egg", "bite", "ball",
    ]

    static func servings(_ said: SpokenItem) -> Double {
        guard let quantity = said.quantity, said.phrase == nil else { return 1 }
        let isCounted = FoodSearch.tokens(said.name).map(FoodSearch.singular).last.map(counted.contains) ?? false
        return quantity > 4 || (quantity > 1 && isCounted) ? 1 : quantity
    }

    /// The menu again as a browser shows it, once, when what loaded has hardly any menu in it.
    private static func rendered(_ visit: RestaurantVisit) async -> RestaurantMenu.Page? {
        guard let site = visit.restaurant.website else { return nil }
        let menu = visit.pages.flatMap(\.links).first { !$0.path.lowercased().hasSuffix(".pdf") } ?? site
        guard !visit.pages.contains(where: \.rendered), visit.pages.dropFirst().allSatisfy({ $0.lines.count < 80 }) else { return nil }
        return await RenderedPage.read(menu)
    }

    // MARK: Helpers

    /// The answer, or nil when it takes longer than `limit`.
    static func first<T: Sendable>(within limit: Duration, _ work: @escaping @MainActor () async -> T) async -> T? {
        let (answers, answer) = AsyncStream.makeStream(of: T?.self)
        let task = Task { answer.yield(await work()) }
        let timer = Task {
            try? await Task.sleep(for: limit)
            answer.yield(nil)
        }
        defer {
            task.cancel()
            timer.cancel()
            answer.finish()
        }
        return await withTaskCancellationHandler {
            for await first in answers { return first }
            return nil
        } onCancel: {
            task.cancel()
        }
    }
}

/// What kind of dish something on a menu is, in the plain names other restaurants use, from its description and photo.
/// Apple Intelligence's on-device model only names it; the numbers come from `SimilarDishes`.
enum DishNames {
    static let instructions = """
        You say what kind of dish something on a restaurant menu is, using the plain names most American restaurants use, \
        so it can be compared with the same dish elsewhere. Name the whole dish, never one ingredient. \
        Examples: "Morning bun" is a cinnamon roll or sticky bun. "Bistecca" is a grilled ribeye steak. \
        "Croque monsieur" is a grilled ham and cheese sandwich.
        """

    static func plain(_ dish: String, menu: String?, photo: CGImage?) async -> [String] {
        guard MealUnderstanding.isModelAvailable, !Task.isCancelled else { return [] }
        let prompt = "Dish: \(dish)" + (menu.map { "\nThe menu says, possibly with other dishes after it:\n\($0)" } ?? "")
        let session = LanguageModelSession(instructions: instructions)
        let options = GenerationOptions(sampling: .greedy)
        do {
            if let photo, #available(iOS 27.0, macOS 27.0, *) {
                return try await session.respond(generating: GeneratedDishNames.self, options: options) {
                    prompt + "\nThis is the restaurant's photo of it."
                    Attachment(photo)
                }.content.names
            }
            let answer = try await session.respond(to: prompt, generating: GeneratedDishNames.self, options: options).content
            // Not on the menu, so it may not be food at all.
            return menu != nil || answer.isFood ? answer.names : []
        } catch {
            return []
        }
    }
}

@Generable
struct GeneratedDishNames: Sendable {
    @Guide(description: "true only when the words name something to eat or drink, false for a remark like 'that's wrong'")
    var isFood: Bool
    @Guide(description: "Common American menu names for this kind of dish, closest first, 1 to 4 words each, without the restaurant's own name for it", .count(1...3))
    var names: [String]
}

/// Roughly where you are, so "Joe's" is the one nearby. Asked for only when you name a restaurant Tally doesn't know,
/// and used only for that Maps search.
@MainActor
final class Whereabouts: NSObject, CLLocationManagerDelegate {
    private static var active: Whereabouts?
    private let manager = CLLocationManager()
    private var answer: CheckedContinuation<CLLocationCoordinate2D?, Never>?
    private let asks: Bool

    private init(asks: Bool) {
        self.asks = asks
        super.init()
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = self
    }

    /// Whether it may show the permission question: only with Tally on screen.
    static var mayAsk = false

    static func current() async -> CLLocationCoordinate2D? {
        guard active == nil else { return nil }
        let one = Whereabouts(asks: mayAsk)
        active = one
        defer { active = nil }
        let timer = Task {
            // Long enough to answer the question the first time.
            try? await Task.sleep(for: one.manager.authorizationStatus == .notDetermined && one.asks ? .seconds(12) : .seconds(3))
            if !Task.isCancelled { one.finish(nil) }
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { one.answer = $0; one.go() }
    }

    private func go() {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if let recent = manager.location, recent.timestamp.timeIntervalSinceNow > -600 { finish(recent.coordinate) } else { manager.requestLocation() }
        case .notDetermined where asks: manager.requestWhenInUseAuthorization()
        default: finish(nil)
        }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        answer?.resume(returning: coordinate)
        answer = nil
    }

    // Core Location calls back on the thread the manager was made on: the main one.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { if answer != nil, self.manager.authorizationStatus != .notDetermined { go() } }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        MainActor.assumeIsolated { finish(coordinate) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(nil) }
    }
}
