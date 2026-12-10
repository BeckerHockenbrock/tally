import Foundation
import SwiftData

/// Fallback for products missing from the branded pack: Open Food Facts' free product and search APIs (open data,
/// ODbL). Only the barcode, or the search words, are sent.
enum OpenFoodFacts {
    enum LookupError: Error { case offline, server }

    private static let userAgent = "Tally/1.0 (personal iOS food log)"
    private static let fields = "code,product_name,brands,nutriments,serving_size,serving_quantity"

    /// The product, nil if Open Food Facts doesn't know it or lacks calories and macros.
    static func product(barcode: String) async throws -> FoodDetail? {
        let code = barcode.filter(\.isNumber)
        guard !code.isEmpty,
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json"
                            + "?fields=\(fields)")
        else { return nil }
        guard let data = try await get(url) else { return nil }
        return product(data, code: code)
    }

    /// The product API's response, nil without a product with calories and macros.
    static func product(_ data: Data, code: String) -> FoodDetail? {
        guard let body = try? JSONDecoder().decode(Response.self, from: data), body.status == 1,
              let product = body.product else { return nil }
        return product.detail(code: code)
    }

    /// Open Food Facts `nutriments` keys (`<key>_100g`, always grams per 100 g) for the nutrients it has, and the
    /// factor to `Micronutrient.unit`.
    static let microKeys: [(key: String, nutrient: Micronutrient, factor: Double)] = [
        ("saturated-fat", .saturatedFat, 1),
        ("cholesterol", .cholesterol, 1000),
        ("calcium", .calcium, 1000),
        ("iron", .iron, 1000),
        ("magnesium", .magnesium, 1000),
        ("phosphorus", .phosphorus, 1000),
        ("potassium", .potassium, 1000),
        ("zinc", .zinc, 1000),
        ("vitamin-c", .vitaminC, 1000),
        ("vitamin-d", .vitaminD, 1_000_000),
        ("caffeine", .caffeine, 1000),
    ]

    /// Products named like the search, best match first: each has every word you typed in its name or brand, and
    /// calories and macros per 100 g. Open Food Facts asks apps to keep searches to about 10 a minute, so this runs
    /// when you ask for it, not on every keystroke.
    static func search(_ query: String, limit: Int = 25) async throws -> [FoodDetail] {
        let words = FoodSearch.queryWords(query)
        guard !words.isEmpty else { return [] }
        var parts = URLComponents(string: "https://search.openfoodfacts.org/search")!
        parts.queryItems = [URLQueryItem(name: "q", value: words.joined(separator: " ")),
                            URLQueryItem(name: "page_size", value: "50"),
                            URLQueryItem(name: "fields", value: fields)]
        guard let url = parts.url, let data = try await get(url) else { return [] }
        return try results(data, words: words, limit: limit)
    }

    /// The search API's response, cleaned up (see `search`).
    static func results(_ data: Data, words: [String], limit: Int) throws -> [FoodDetail] {
        guard let body = try? JSONDecoder().decode(SearchResponse.self, from: data) else { throw LookupError.server }
        var found: [FoodDetail] = []
        // The same product entered twice, often under another brand spelling ("Kinder", "Ferrero"): keep the first
        // (search ranks the most scanned first).
        var shown: [String: [FoodSummary]] = [:]
        for hit in body.hits {
            guard let code = hit.code, let food = hit.detail(code: code), food.energyAddsUp else { continue }
            let have = Set(FoodSearch.tokens("\(food.summary.name) \(food.summary.brand ?? "")").map(FoodSearch.singular))
            guard words.allSatisfy({ word in have.contains(FoodSearch.singular(word)) || have.contains { $0.hasPrefix(word) } })
            else { continue }
            let key = FoodSearch.tokens(food.summary.name).map(FoodSearch.singular).sorted().joined(separator: " ")
            guard !found.contains(where: { $0.summary.sourceID == food.summary.sourceID }),
                  !(shown[key] ?? []).contains(where: { Self.close($0, food.summary) }) else { continue }
            shown[key, default: []].append(food.summary)
            found.append(food)
            if found.count == limit { break }
        }
        return found
    }

    /// kcal and macros per 100 g within 10% (or 2 units): label rounding and recipe updates between entries.
    private static func close(_ a: FoodSummary, _ b: FoodSummary) -> Bool {
        zip([a.kcal, a.protein, a.carbs, a.fat], [b.kcal, b.protein, b.carbs, b.fat])
            .allSatisfy { abs($0 - $1) <= max(2.0, 0.1 * max($0, $1)) }
    }

    /// The body of a 200, nil for a 404.
    private static func get(_ url: URL) async throws -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw LookupError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { return nil }
        guard status == 200 else { throw LookupError.server }
        return data
    }

    private struct Response: Decodable {
        let status: Int?
        let product: Product?
    }

    private struct SearchResponse: Decodable {
        let hits: [Product]
    }

    private struct Product: Decodable {
        let code: String?
        let product_name: String?
        let brands: Brands?
        let serving_size: String?
        let serving_quantity: FlexibleDouble?
        let nutriments: [String: FlexibleDouble]?

        func detail(code: String) -> FoodDetail? {
            let n = nutriments ?? [:]
            func value(_ key: String) -> Double? { n["\(key)_100g"]?.value }
            guard let protein = value("proteins"), let carbs = value("carbohydrates"), let fat = value("fat") else {
                return nil
            }
            let kcal = value("energy-kcal") ?? value("energy").map { $0 / 4.184 } ?? (protein * 4 + carbs * 4 + fat * 9)
            let name = (product_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, kcal <= 950, protein + carbs + fat <= 105 else { return nil }
            let brand = brands?.first.map { $0 == $0.lowercased() ? $0.capitalized : $0 }  // "kinder" → "Kinder"
            var portions: [Portion] = []
            if let grams = serving_quantity?.value, grams > 0, grams < 5000 {
                let label = (serving_size?.isEmpty == false ? serving_size! : "1 serving")
                portions.append(Portion(label: label.lowercased(), grams: grams))
            }
            let summary = FoodSummary(id: 0, sourceID: "off:\(Barcode.normalized(code) ?? code)", name: name,
                                      brand: brand?.isEmpty == true ? nil : brand, kind: "branded", source: "off",
                                      kcal: kcal, protein: protein, carbs: carbs, fat: fat,
                                      defaultPortion: portions.first)
            // Only keys the product has: a missing key stays unknown, not 0.
            var micros: [Int: Double] = [:]
            for (key, nutrient, factor) in OpenFoodFacts.microKeys {
                if let grams = value(key) { micros[nutrient.rawValue] = grams * factor }
            }
            micros = Micronutrient.plausible(micros)
            // Saturated fat is part of fat: more than fat (beyond rounding) is a typo in one of them.
            if let saturated = micros[Micronutrient.saturatedFat.rawValue], saturated > fat + 0.5 {
                micros[Micronutrient.saturatedFat.rawValue] = nil
            }
            return FoodDetail(summary: summary, fiber: value("fiber"), sugar: value("sugars"),
                              sodium: value("sodium").map { $0 * 1000 }, portions: portions + [.gram, .ounce],
                              micros: micros)
        }
    }

    /// "Kodiak Cakes, Kodiak" from the product API; ["xx:Kodiak Cakes"] from search. `first` is the main brand.
    private struct Brands: Decodable {
        let first: String?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            let names = (try? c.decode([String].self))
                ?? (try? c.decode(String.self)).map { $0.split(separator: ",").map(String.init) } ?? []
            first = names.lazy
                .map { name in  // drop a language tag: "xx:Kodiak Cakes"
                    let parts = name.split(separator: ":", maxSplits: 1)
                    return String(parts.count == 2 && parts[0].count == 2 ? parts[1] : parts[0])
                }
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
        }
    }

    /// Open Food Facts sends numbers as numbers or strings.
    private struct FlexibleDouble: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            let raw = (try? c.decode(Double.self))
                ?? (try? c.decode(String.self)).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
            value = raw.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }
    }
}

/// Barcode → food: foods you've scanned before, then the branded pack, then Open Food Facts.
@MainActor
enum BarcodeLookup {
    enum Result {
        case found(FoodDetail)
        case notFound
        case failed(String)
    }

    static func find(_ code: String, context: ModelContext) async -> Result {
        guard let key = Barcode.normalized(code) else { return .notFound }
        if let saved = FoodLibrary.saved(barcode: key, context: context) {
            return .found(saved.detail)
        }
        if let product = await FoodDatabase.shared?.product(barcode: code) {
            FoodLibrary.remember(product, barcode: key, context: context)
            return .found(product)
        }
        do {
            guard let product = try await OpenFoodFacts.product(barcode: code) else { return .notFound }
            FoodLibrary.remember(product, barcode: key, context: context)
            return .found(product)
        } catch OpenFoodFacts.LookupError.offline {
            return .failed("You're offline, and this product isn't in the grocery pack.")
        } catch {
            return .failed("Couldn't reach Open Food Facts. Try again in a moment.")
        }
    }
}

private extension FoodDetail {
    /// Calories agree with 4/4/9 within 15% or 20 kcal (scripts/datacheck.py), with fiber counted as carbs (US
    /// labels), at 2 kcal/g, or on top of carbs (EU labels leave it out of carbs). Shopper-entered products with
    /// a typo in a number fail this.
    var energyAddsUp: Bool {
        let s = summary
        let fiber = min(self.fiber ?? 0, s.carbs)
        let base = 4 * s.protein + 9 * s.fat
        let tolerance = max(20, 0.15 * s.kcal)
        return [4 * s.carbs, 4 * (s.carbs - fiber) + 2 * fiber, 4 * s.carbs + 2 * (self.fiber ?? 0)]
            .contains { abs(s.kcal - (base + $0)) <= tolerance }
    }
}
