import Foundation
import SQLite3

/// Read-only access to the bundled core.sqlite (see scripts/build_core_db.py).
actor FoodDatabase {
    static let shared: FoodDatabase? = try? FoodDatabase()

    // Only touched inside the actor, plus deinit once nothing else can reach it.
    nonisolated(unsafe) private let db: OpaquePointer

    init(url: URL? = Bundle.main.url(forResource: "core", withExtension: "sqlite")) throws {
        guard let url else { throw FoodDatabaseError.missing }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw FoodDatabaseError.open(url.path)
        }
        db = handle
    }

    deinit { sqlite3_close(db) }

    // MARK: Search

    func search(_ query: String, limit: Int = 40) -> [FoodSummary] {
        let words = FoodSearch.queryWords(query)
        guard !words.isEmpty else { return [] }
        let prefixLast = !query.hasSuffix(" ")
        var candidates = fetchCandidates(FoodSearch.ftsQuery(words, prefixLast: prefixLast))
        if candidates.isEmpty, words.count > 1 {
            candidates = fetchCandidates(FoodSearch.ftsQuery(words, prefixLast: prefixLast, op: " OR "))
        }
        return FoodSearch.rank(candidates, queryWords: words, prefixLast: prefixLast, limit: limit)
    }

    private static let summaryColumns = """
        f.id, f.source_id, f.display_name, f.brand, f.kind, f.source, f.kcal, f.protein, f.carbs, f.fat,
        (SELECT label FROM portion p WHERE p.food_id = f.id ORDER BY seq LIMIT 1),
        (SELECT grams FROM portion p WHERE p.food_id = f.id ORDER BY seq LIMIT 1),
        f.niche, f.boost, f.serving_only, f.keywords, f.brand_aliases
        """

    /// Up to 2000 generic foods plus up to 500 restaurant items, merged in bm25 order, so the ~25k chain
    /// items can't crowd generic foods out of the candidates.
    private func fetchCandidates(_ match: String) -> [FoodSearch.Candidate] {
        func fetch(restaurants: Bool) -> [(candidate: FoodSearch.Candidate, bm: Double)] {
            let sql = """
                SELECT \(Self.summaryColumns), bm25(food_fts, 10.0, 4.0, 1.0) AS bm
                FROM food_fts JOIN food f ON f.id = food_fts.rowid
                WHERE food_fts MATCH ? AND f.kind \(restaurants ? "=" : "!=") 'restaurant'
                ORDER BY bm LIMIT \(restaurants ? FoodSearch.restaurantCandidateLimit : FoodSearch.candidateLimit)
                """
            return query(sql, bind: [match]) { stmt in
                (FoodSearch.Candidate(summary: Self.summary(stmt), niche: sqlite3_column_int(stmt, 12) != 0,
                                      boost: sqlite3_column_double(stmt, 13), keywords: Self.text(stmt, 15),
                                      brandAliases: Self.text(stmt, 16)),
                 sqlite3_column_double(stmt, 17))
            }
        }
        // Stable merge by bm25: on ties generic foods stay first, as in scripts/foodsearch.py.
        return (fetch(restaurants: false) + fetch(restaurants: true)).enumerated()
            .sorted { $0.element.bm != $1.element.bm ? $0.element.bm < $1.element.bm : $0.offset < $1.offset }
            .map(\.element.candidate)
    }

    // MARK: Detail

    func detail(sourceID: String) -> FoodDetail? {
        let sql = "SELECT \(Self.summaryColumns), f.fiber, f.sugar, f.sodium, f.data_year FROM food f WHERE f.source_id = ?"
        guard let row = query(sql, bind: [sourceID], map: { stmt in
            (Self.summary(stmt), Self.optionalDouble(stmt, 17), Self.optionalDouble(stmt, 18), Self.optionalDouble(stmt, 19),
             Self.optionalDouble(stmt, 20).map(Int.init))
        }).first else { return nil }
        let portions = query("SELECT label, grams FROM portion WHERE food_id = ? ORDER BY seq", bind: [row.0.id]) { stmt in
            Portion(label: Self.text(stmt, 0) ?? "", grams: sqlite3_column_double(stmt, 1))
        }
        var seen = Set<String>()
        let units: [Portion] = row.0.servingOnly ? [] : [.gram, .ounce]
        let all = (portions + units).filter { $0.grams > 0 && seen.insert($0.label).inserted }
        return FoodDetail(summary: row.0, fiber: row.1, sugar: row.2, sodium: row.3, portions: all, dataYear: row.4)
    }

    // MARK: SQLite helpers

    private static func summary(_ stmt: OpaquePointer) -> FoodSummary {
        let portion: Portion? = text(stmt, 10).map { Portion(label: $0, grams: sqlite3_column_double(stmt, 11)) }
        return FoodSummary(id: sqlite3_column_int64(stmt, 0), sourceID: text(stmt, 1) ?? "", name: text(stmt, 2) ?? "",
                           brand: text(stmt, 3), kind: text(stmt, 4) ?? "generic", source: text(stmt, 5) ?? "",
                           kcal: sqlite3_column_double(stmt, 6), protein: sqlite3_column_double(stmt, 7),
                           carbs: sqlite3_column_double(stmt, 8), fat: sqlite3_column_double(stmt, 9),
                           defaultPortion: portion, servingOnly: sqlite3_column_int(stmt, 14) != 0)
    }

    private static func text(_ stmt: OpaquePointer, _ i: Int32) -> String? {
        sqlite3_column_text(stmt, i).map { String(cString: $0) }
    }

    private static func optionalDouble(_ stmt: OpaquePointer, _ i: Int32) -> Double? {
        sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i)
    }

    private func query<T>(_ sql: String, bind: [Any], map: (OpaquePointer) -> T) -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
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
