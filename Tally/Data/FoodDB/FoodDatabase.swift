import Foundation
import SQLite3

/// Read-only access to the bundled core.sqlite (see scripts/build_core_db.py) and, once downloaded,
/// the grocery-brand pack branded.sqlite (scripts/build_branded_db.py). Both share one schema.
actor FoodDatabase {
    static let shared: FoodDatabase? = try? FoodDatabase(brandedURL: BrandedPack.installedURL)

    // Only touched inside the actor, plus deinit once nothing else can reach them.
    nonisolated(unsafe) private let db: OpaquePointer
    nonisolated(unsafe) private var branded: OpaquePointer?

    /// Source ids of verified foods (core.sqlite `verified`, see scripts/data/verified_foods.csv): checked by hand
    /// against a second source. They show a check mark wherever they're listed.
    nonisolated let verifiedSourceIDs: Set<String>

    /// Every restaurant chain with a menu here, and the other ways its name is said ("cfa", "chickfila").
    nonisolated let chains: [(name: String, aliases: [String])]

    /// Whether a food shows the verified check mark. Grocery products, custom foods and foods logged from an older
    /// database that no longer verifies them don't.
    nonisolated static func isVerified(_ sourceID: String) -> Bool {
        shared?.verifiedSourceIDs.contains(sourceID) ?? false
    }

    init(url: URL? = Bundle.main.url(forResource: "core", withExtension: "sqlite"), brandedURL: URL? = nil) throws {
        guard let url else { throw FoodDatabaseError.missing }
        db = try Self.open(url)
        verifiedSourceIDs = Self.verifiedIDs(db)
        chains = Self.chains(db)
        if let brandedURL, FileManager.default.fileExists(atPath: brandedURL.path) {
            branded = try? Self.open(brandedURL)
        }
    }

    deinit {
        sqlite3_close(db)
        sqlite3_close(branded)
    }

    private static func open(_ url: URL) throws -> OpaquePointer {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw FoodDatabaseError.open(url.path)
        }
        return handle
    }

    var hasBrandedPack: Bool { branded != nil }

    /// Empty for a database built before the `verified` column existed (the query fails to prepare).
    private static func verifiedIDs(_ handle: OpaquePointer) -> Set<String> {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT source_id FROM food WHERE verified = 1", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var ids = Set<String>()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let text = sqlite3_column_text(stmt, 0) { ids.insert(String(cString: text)) }
        }
        return ids
    }

    private static func chains(_ handle: OpaquePointer) -> [(name: String, aliases: [String])] {
        var stmt: OpaquePointer?
        let sql = "SELECT brand, MAX(brand_aliases) FROM food WHERE kind = 'restaurant' AND brand > '' GROUP BY brand ORDER BY brand"
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [(name: String, aliases: [String])] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let name = text(stmt, 0) else { continue }
            out.append((name, (text(stmt, 1) ?? "").split(separator: "|").map(String.init)))
        }
        return out
    }

    /// Sit-down chains, whose plates are like an independent restaurant's.
    private static let sitDown = [
        "BJ's Restaurant", "TGI Fridays", "Perkins", "Red Robin", "IHOP", "Bob Evans", "Yard House", "Chili's",
        "California Pizza Kitchen", "Applebee's", "Red Lobster", "Denny's", "Friendly's", "Joe's Crab Shack", "Famous Dave's",
        "Carrabba's Italian Grill", "Olive Garden", "Ruby Tuesday", "LongHorn Steakhouse", "O'Charley's", "McAlister's Deli",
        "P.F. Chang's", "On The Border", "Bonefish Grill", "Outback Steakhouse", "Romano's Macaroni Grill", "Hooters",
        "The Capital Grille", "Noodles & Company", "Panera Bread", "Jason's Deli", "Shake Shack",
    ]

    /// Every dish those chains publish, one serving each, for `SimilarDishes`.
    nonisolated var sitDownDishes: [SimilarDishes.Dish] {
        var stmt: OpaquePointer?
        let names = Self.sitDown.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'" }.joined(separator: ",")
        let sql = """
            SELECT f.display_name, f.brand, f.kcal * p.grams / 100, f.protein * p.grams / 100, f.carbs * p.grams / 100, f.fat * p.grams / 100
            FROM food f JOIN portion p ON p.food_id = f.id AND p.seq = (SELECT MIN(seq) FROM portion WHERE food_id = f.id)
            WHERE f.kind = 'restaurant' AND f.duplicate_of IS NULL AND f.brand IN (\(names))
              AND COALESCE(f.category, '') NOT IN ('Beverages', 'Toppings & Ingredients') AND f.kcal * p.grams >= 10000
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [SimilarDishes.Dish] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let name = Self.text(stmt, 0), let brand = Self.text(stmt, 1) else { continue }
            out.append(.init(name: name, brand: brand, kcal: sqlite3_column_double(stmt, 2), protein: sqlite3_column_double(stmt, 3),
                             carbs: sqlite3_column_double(stmt, 4), fat: sqlite3_column_double(stmt, 5)))
        }
        return out
    }

    /// Starts using a freshly downloaded (or removed, with nil) branded pack.
    func setBrandedPack(_ url: URL?) throws {
        let new = try url.map(Self.open)
        sqlite3_close(branded)
        branded = new
    }

    // MARK: Search

    /// `personal`: your logged and scanned foods with their usage; they rank up and join even when FTS
    /// doesn't find them.
    /// Empty once the calling task is cancelled (a newer keystroke's search replaced it).
    func search(_ query: String, limit: Int = 40, personal: [FoodSearch.Personal] = []) -> [FoodSummary] {
        let words = FoodSearch.queryWords(query)
        guard !words.isEmpty, !Task.isCancelled else { return [] }
        stopQueriesWhenCancelled(true)
        defer { stopQueriesWhenCancelled(false) }
        let prefixLast = !query.hasSuffix(" ")
        var candidates = fetchCandidates(FoodSearch.ftsQuery(words, prefixLast: prefixLast),
                                         branded: FoodSearch.brandedFTSQuery(words, prefixLast: prefixLast))
        if candidates.isEmpty, words.count > 1 {
            candidates = fetchCandidates(FoodSearch.ftsQuery(words, prefixLast: prefixLast, op: " OR "),
                                         branded: FoodSearch.brandedFTSQuery(words, prefixLast: prefixLast, op: " OR "))
        }
        guard !Task.isCancelled else { return [] }
        candidates = FoodSearch.addPersonal(personal, to: candidates, queryWords: words, prefixLast: prefixLast)
        return FoodSearch.rank(candidates, queryWords: words, prefixLast: prefixLast, limit: limit)
    }

    /// While on, a query stops once its task is cancelled. Each keystroke cancels the last one's search, and
    /// without this they'd all run to the end, one after another on this actor, before the newest could start:
    /// right after launch, while the files are still being read from disk, the list lagged a keystroke behind.
    /// Only searches use it, so a cancelled detail or barcode lookup is never mistaken for "not found".
    private func stopQueriesWhenCancelled(_ on: Bool) {
        for handle in [db, branded].compactMap({ $0 }) {
            if on {
                sqlite3_progress_handler(handle, 1000, { _ in Task.isCancelled ? 1 : 0 }, nil)
            } else {
                sqlite3_progress_handler(handle, 0, nil, nil)
            }
        }
    }

    private static let summaryColumns = """
        f.id, f.source_id, f.display_name, f.brand, f.kind, f.source, f.kcal, f.protein, f.carbs, f.fat,
        (SELECT label FROM portion p WHERE p.food_id = f.id ORDER BY seq LIMIT 1),
        (SELECT grams FROM portion p WHERE p.food_id = f.id ORDER BY seq LIMIT 1),
        f.niche, f.boost, f.serving_only, f.keywords, f.brand_aliases, f.category
        """

    /// Up to 2000 generic foods, 500 restaurant items and 500 grocery products, merged in bm25 order, so the
    /// ~25k chain items and ~400k products can't crowd generic foods out of the candidates.
    /// `brandedMatch` is the grocery pack's query (see `FoodSearch.brandedFTSQuery`); nil skips the pack.
    private func fetchCandidates(_ match: String, branded brandedMatch: String?) -> [FoodSearch.Candidate] {
        func fetch(_ handle: OpaquePointer, _ match: String, _ filter: String, limit: Int)
            -> [(candidate: FoodSearch.Candidate, bm: Double)] {
            // Rank and cut to `limit` first, then read columns and portions for just those rows: SQLite would
            // otherwise compute every column, portion lookups included, for all matches before sorting.
            let sql = """
                WITH hits AS (
                    SELECT f.id, bm25(food_fts, 10.0, 4.0, 1.0) AS bm
                    FROM food_fts JOIN food f ON f.id = food_fts.rowid
                    WHERE food_fts MATCH ? \(filter)
                    ORDER BY bm LIMIT \(limit))
                SELECT \(Self.summaryColumns), hits.bm
                FROM hits JOIN food f ON f.id = hits.id
                ORDER BY hits.bm
                """
            return query(sql, on: handle, bind: [match]) { stmt in
                (FoodSearch.Candidate(summary: Self.summary(stmt), niche: sqlite3_column_int(stmt, 12) != 0,
                                      boost: sqlite3_column_double(stmt, 13), keywords: Self.text(stmt, 15),
                                      brandAliases: Self.text(stmt, 16)),
                 sqlite3_column_double(stmt, 18))
            }
        }
        var pools = fetch(db, match, "AND f.kind != 'restaurant'", limit: FoodSearch.candidateLimit)
            + fetch(db, match, "AND f.kind = 'restaurant'", limit: FoodSearch.restaurantCandidateLimit)
        if let branded, let brandedMatch {
            pools += fetch(branded, brandedMatch, "", limit: FoodSearch.brandedCandidateLimit)
        }
        // Stable merge by bm25: on ties generic foods stay first, as in scripts/foodsearch.py.
        return pools.enumerated()
            .sorted { $0.element.bm != $1.element.bm ? $0.element.bm < $1.element.bm : $0.offset < $1.offset }
            .map(\.element.candidate)
    }

    // MARK: Detail

    func detail(sourceID: String) -> FoodDetail? {
        guard let handle = sourceID.hasPrefix("branded:") ? branded : db else { return nil }
        if let found = detail(on: handle, where: "f.source_id = ?", sourceID) { return found }
        // A pack rebuild can file a product under another of its sizes' barcodes: find it by that barcode.
        guard handle == branded else { return nil }
        return detail(on: handle, where: "f.id = (SELECT food_id FROM barcode WHERE upc = ?)",
                      String(sourceID.dropFirst("branded:".count)))
    }

    /// A grocery product by barcode (UPC-A, EAN-13, EAN-8, UPC-E), from the branded pack.
    func product(barcode: String) -> FoodDetail? {
        guard let branded else { return nil }
        for key in Barcode.lookupKeys(barcode) {
            if let found = detail(on: branded, where: "f.id = (SELECT food_id FROM barcode WHERE upc = ?)", key) {
                return found
            }
        }
        return nil
    }

    private func detail(on handle: OpaquePointer, where condition: String, _ value: String) -> FoodDetail? {
        let sql = "SELECT \(Self.summaryColumns), f.fiber, f.sugar, f.sodium, f.data_year FROM food f WHERE \(condition) LIMIT 1"
        guard let row = query(sql, on: handle, bind: [value], map: { stmt in
            (Self.summary(stmt), Self.optionalDouble(stmt, 18), Self.optionalDouble(stmt, 19), Self.optionalDouble(stmt, 20),
             Self.optionalDouble(stmt, 21).map(Int.init))
        }).first else { return nil }
        let portions = query("SELECT label, grams FROM portion WHERE food_id = ? ORDER BY seq", on: handle,
                             bind: [row.0.id]) { stmt in
            Portion(label: Self.text(stmt, 0) ?? "", grams: sqlite3_column_double(stmt, 1))
        }
        var seen = Set<String>()
        let units: [Portion] = row.0.servingOnly ? [] : [.gram, .ounce]
        let all = (portions + units).filter { $0.grams > 0 && seen.insert($0.label).inserted }
        return FoodDetail(summary: row.0, fiber: row.1, sugar: row.2, sodium: row.3, portions: all, dataYear: row.4,
                          micros: micros(of: row.0, on: handle))
    }

    /// USDA id 2041, "Tocopherols and tocotrienols". core.sqlite built before the fix in
    /// scripts/build_core_db.py (`NBR_OVERRIDES`) files FNDDS foods' vitamin E (alpha-tocopherol) under it.
    private static let fnddsVitaminE = 2041

    /// The grocery pack's label micronutrients: food columns `n<USDA id>` (scripts/build_branded_db.py, `MICROS`).
    static let brandedMicroIDs = [1258, 1253, 1087, 1089, 1092, 1162, 1114, 1106, 1057]

    /// Vitamins, minerals and caffeine per 100 g. A grocery pack from before schema 3 has no micronutrient
    /// columns (the query fails to prepare), so its foods have none.
    private func micros(of food: FoodSummary, on handle: OpaquePointer) -> [Int: Double] {
        if handle == branded {
            let ids = Self.brandedMicroIDs
            let columns = ids.map { "n\($0)" }.joined(separator: ", ")
            let rows = query("SELECT \(columns) FROM food WHERE id = ?", on: handle, bind: [food.id]) { stmt in
                ids.indices.compactMap { i in Self.optionalDouble(stmt, Int32(i)).map { (ids[i], $0) } }
            }
            return Dictionary(rows.first ?? [], uniquingKeysWith: { a, _ in a })
        }
        let ids = (Micronutrient.ids + [Self.fnddsVitaminE]).map(String.init).joined(separator: ",")
        let rows = query("SELECT nutrient_id, amount FROM nutrient WHERE food_id = ? AND nutrient_id IN (\(ids))",
                         on: handle, bind: [food.id]) { stmt in
            (Int(sqlite3_column_int64(stmt, 0)), sqlite3_column_double(stmt, 1))
        }
        var out = Dictionary(rows, uniquingKeysWith: { a, _ in a })
        let tocopherols = out.removeValue(forKey: Self.fnddsVitaminE)
        // Only FNDDS: in Foundation foods 2041 really is every tocopherol together, not vitamin E.
        if food.source == "fndds", out[Micronutrient.vitaminE.rawValue] == nil, let tocopherols {
            out[Micronutrient.vitaminE.rawValue] = tocopherols
        }
        return out
    }

    // MARK: SQLite helpers

    private static func summary(_ stmt: OpaquePointer) -> FoodSummary {
        let portion: Portion? = text(stmt, 10).map { Portion(label: $0, grams: sqlite3_column_double(stmt, 11)) }
        return FoodSummary(id: sqlite3_column_int64(stmt, 0), sourceID: text(stmt, 1) ?? "", name: text(stmt, 2) ?? "",
                           brand: text(stmt, 3), kind: text(stmt, 4) ?? "generic", source: text(stmt, 5) ?? "",
                           kcal: sqlite3_column_double(stmt, 6), protein: sqlite3_column_double(stmt, 7),
                           carbs: sqlite3_column_double(stmt, 8), fat: sqlite3_column_double(stmt, 9),
                           defaultPortion: portion, servingOnly: sqlite3_column_int(stmt, 14) != 0, category: text(stmt, 17))
    }

    private static func text(_ stmt: OpaquePointer, _ i: Int32) -> String? {
        sqlite3_column_text(stmt, i).map { String(cString: $0) }
    }

    private static func optionalDouble(_ stmt: OpaquePointer, _ i: Int32) -> Double? {
        sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
    }

    private func query<T>(_ sql: String, on handle: OpaquePointer, bind: [Any], map: (OpaquePointer) -> T) -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in bind.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case let s as String: sqlite3_bind_text(stmt, index, s, -1, transient)
            case let n as Int64: sqlite3_bind_int64(stmt, index, n)
            default: break
            }
        }
        var rows: [T] = []
        while sqlite3_step(stmt) == SQLITE_ROW { rows.append(map(stmt)) }
        return rows
    }
}

enum FoodDatabaseError: Error {
    case missing
    case open(String)
}
