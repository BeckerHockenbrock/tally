import Foundation
import SwiftData

/// Barcode fallback for products missing from the branded pack: Open Food Facts' free product API
/// (open data, ODbL). Only the barcode is sent.
enum OpenFoodFacts {
    enum LookupError: Error { case offline, server }

    private static let userAgent = "Tally/1.0 (personal iOS food log)"

    /// The product, nil if Open Food Facts doesn't know it or lacks calories and macros.
    static func product(barcode: String) async throws -> FoodDetail? {
        let code = barcode.filter(\.isNumber)
        guard !code.isEmpty,
              let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code).json"
                            + "?fields=code,product_name,brands,nutriments,serving_size,serving_quantity")
        else { return nil }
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
        guard let body = try? JSONDecoder().decode(Response.self, from: data), body.status == 1,
              let product = body.product else { return nil }
        return product.detail(code: code)
    }

    private struct Response: Decodable {
        let status: Int?
        let product: Product?
    }

    private struct Product: Decodable {
        let product_name: String?
        let brands: String?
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
            let brand = brands?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
            var portions: [Portion] = []
            if let grams = serving_quantity?.value, grams > 0, grams < 5000 {
                let label = (serving_size?.isEmpty == false ? serving_size! : "1 serving")
                portions.append(Portion(label: label.lowercased(), grams: grams))
            }
            let summary = FoodSummary(id: 0, sourceID: "off:\(Barcode.normalized(code) ?? code)", name: name,
                                      brand: brand?.isEmpty == true ? nil : brand, kind: "branded", source: "off",
                                      kcal: kcal, protein: protein, carbs: carbs, fat: fat,
                                      defaultPortion: portions.first)
            return FoodDetail(summary: summary, fiber: value("fiber"), sugar: value("sugars"),
                              sodium: value("sodium").map { $0 * 1000 }, portions: portions + [.gram, .ounce])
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
