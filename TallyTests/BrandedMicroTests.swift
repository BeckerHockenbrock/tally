import Foundation
import SQLite3
import Testing
@testable import Tally

/// The grocery pack's label micronutrients (food columns n<USDA id>, pack schema 3), and packs from before them.
struct BrandedMicroTests {
    /// A one-food pack with the columns FoodDatabase reads; `micros` adds schema 3's n<id> columns.
    static func makePack(micros: [Int: Double]?) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "branded-\(UUID().uuidString).sqlite")
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(db) }
        let microColumns = micros == nil ? "" : ", " + FoodDatabase.brandedMicroIDs.map { "n\($0) REAL" }.joined(separator: ", ")
        let values = micros.map { m in
            ", " + FoodDatabase.brandedMicroIDs.map { m[$0].map { "\($0)" } ?? "NULL" }.joined(separator: ", ")
        } ?? ""
        let sql = """
            CREATE TABLE food(id INTEGER PRIMARY KEY, source_id TEXT, source TEXT, kind TEXT, display_name TEXT,
                description TEXT, brand TEXT, brand_aliases TEXT, category TEXT, niche INTEGER DEFAULT 0,
                boost REAL DEFAULT 0, keywords TEXT, kcal REAL, protein REAL, carbs REAL, fat REAL, fiber REAL,
                sugar REAL, sodium REAL, kcal_estimated INTEGER DEFAULT 0, serving_only INTEGER DEFAULT 0,
                data_year INTEGER\(microColumns));
            CREATE TABLE portion(food_id INTEGER, seq INTEGER, label TEXT, grams REAL);
            CREATE TABLE barcode(upc TEXT PRIMARY KEY, food_id INTEGER);
            INSERT INTO food VALUES (10000001, 'branded:1234', 'branded', 'branded', 'Test Milk', 'TEST MILK',
                'Test', NULL, NULL, 0, 0, NULL, 60, 3.3, 4.8, 3.3, 0, 4.8, 44, 0, 0, NULL\(values));
            INSERT INTO portion VALUES (10000001, 0, '1 cup', 240);
            INSERT INTO barcode VALUES ('1234', 10000001);
            """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "sqlite", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        return url
    }

    @Test func packMicrosReachFoodDetail() async throws {
        let url = try Self.makePack(micros: [1087: 125, 1114: 1.2, 1258: 1.9])
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try FoodDatabase(brandedURL: url)
        let detail = try #require(await db.detail(sourceID: "branded:1234"))
        #expect(detail.micros == [1087: 125, 1114: 1.2, 1258: 1.9])  // NULL columns stay missing, not zero
        let cup = detail.nutrition(grams: 240)
        #expect(abs((cup.amount(.calcium) ?? 0) - 300) < 0.01)
        #expect(cup.amount(.caffeine) == nil)
    }

    @Test func packWithoutMicroColumnsStillOpens() async throws {
        let url = try Self.makePack(micros: nil)
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try FoodDatabase(brandedURL: url)
        let detail = try #require(await db.detail(sourceID: "branded:1234"))
        #expect(detail.micros.isEmpty)
        #expect(detail.summary.name == "Test Milk")
    }

    /// The real pack, when built: most products list calcium and iron on the label.
    @Test(.enabled(if: BrandedTests.packBuilt)) func builtPackHasLabelMicros() async throws {
        var db: OpaquePointer?
        guard sqlite3_open_v2(BrandedTests.packURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*), COUNT(n1087), COUNT(n1258) FROM food", -1, &stmt, nil) == SQLITE_OK
        else { Issue.record("pack has no micronutrient columns; rebuild it"); return }
        defer { sqlite3_finalize(stmt) }
        #expect(sqlite3_step(stmt) == SQLITE_ROW)
        let total = Double(sqlite3_column_int64(stmt, 0))
        #expect(Double(sqlite3_column_int64(stmt, 1)) / total > 0.6)
        #expect(Double(sqlite3_column_int64(stmt, 2)) / total > 0.6)
    }
}
