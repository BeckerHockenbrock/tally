import Foundation
import Testing
@testable import Tally

/// Barcode helpers, plus search and barcode lookup against data/build/branded.sqlite when it has been built
/// (scripts/build_branded_db.py). Those tests are skipped on machines without the pack.
struct BrandedTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static let packURL = repo.appending(path: "data/build/branded.sqlite")
    static var packBuilt: Bool { FileManager.default.fileExists(atPath: packURL.path) }

    static func database() throws -> FoodDatabase {
        try FoodDatabase(brandedURL: packURL)
    }

    @Test func barcodesNormalize() {
        #expect(Barcode.normalized("0 12345 67890 5") == "12345678905")
        #expect(Barcode.normalized("0012345678905") == "12345678905")
        #expect(Barcode.normalized("12345") == nil)
        #expect(Barcode.normalized("") == nil)
    }

    @Test func upcEExpands() {
        // Standard examples: UPC-E 04252614 is UPC-A 042100005264; 01234565 is 012345000065.
        #expect(Barcode.upcEToUPCA("04252614") == "042100005264")
        #expect(Barcode.upcEToUPCA("01234565") == "012345000065")
        #expect(Barcode.upcEToUPCA("1234567") == nil)
        #expect(Barcode.lookupKeys("04252614") == ["4252614", "42100005264"])
    }

    @Test(.enabled(if: BrandedTests.packBuilt)) func brandedGoldenQueriesHitTop3() async throws {
        let db = try Self.database()
        #expect(await db.hasBrandedPack)
        let cases = try FoodSearchTests.golden(FoodSearchTests.goldenURL)
            + FoodSearchTests.golden(Self.repo.appending(path: "scripts/data/search_golden_branded.tsv"))
        var failures: [String] = []
        let clock = ContinuousClock()
        var slowest = Duration.zero
        for (query, pattern) in cases {
            let regex = try Regex(pattern).ignoresCase()
            var results: [FoodSummary] = []
            let elapsed = await clock.measure { results = await db.search(query) }
            slowest = max(slowest, elapsed)
            let names = results.prefix(3).map(\.name)
            if !names.contains(where: { $0.contains(regex) }) {
                failures.append("\(query) → \(names)")
            }
        }
        print("Swift golden with branded pack: \(cases.count) queries · misses \(failures.count) · slowest \(slowest)")
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    /// Search runs on every keystroke, so time every prefix typed on the way to each golden query
    /// ("c", "ch", "chi"...), not just the finished words. Prints mean / p95 / max and the slowest prefixes.
    @Test(.enabled(if: BrandedTests.packBuilt)) func keystrokeLatency() async throws {
        let db = try Self.database()
        let queries = try (FoodSearchTests.golden(FoodSearchTests.goldenURL)
            + FoodSearchTests.golden(Self.repo.appending(path: "scripts/data/search_golden_branded.tsv"))).map(\.query)
        var prefixes = Set<String>()
        for q in queries {
            for end in q.indices.dropFirst() + [q.endIndex] where !q[..<end].hasSuffix(" ") {
                prefixes.insert(String(q[..<end]))
            }
        }
        _ = await db.search("warm up")
        let clock = ContinuousClock()
        var timings: [(ms: Double, prefix: String)] = []
        for prefix in prefixes.sorted() {
            let elapsed = await clock.measure { _ = await db.search(prefix) }
            timings.append((Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000, prefix))
        }
        timings.sort { $0.ms > $1.ms }
        let ms = timings.map(\.ms)
        let mean = ms.reduce(0, +) / Double(ms.count)
        let p95 = ms[ms.count / 20]
        print(String(format: "Keystroke latency: %d prefixes · mean %.1f ms · p95 %.1f ms · max %.1f ms",
                     ms.count, mean, p95, ms[0]))
        print("Slowest: " + timings.prefix(10).map { String(format: "%@ %.0f", $0.prefix, $0.ms) }.joined(separator: ", "))
    }

    @Test(.enabled(if: BrandedTests.packBuilt)) func brandedSearchNamesTheBrand() async throws {
        let db = try Self.database()
        let results = await db.search("chobani greek yogurt")
        let first = try #require(results.first)
        #expect(first.brand == "Chobani")
        #expect(first.kind == "branded")
        #expect(first.sourceID.hasPrefix("branded:"))
        let detail = try #require(await db.detail(sourceID: first.sourceID))
        #expect(detail.summary.name == first.name)
    }

    @Test(.enabled(if: BrandedTests.packBuilt)) func barcodeFindsProductInAnySize() async throws {
        let db = try Self.database()
        // Take a food stored once for several sizes, and look it up by each of its barcodes.
        let pairs = try SQLiteProbe.rows(Self.packURL, """
            SELECT b.upc, f.source_id FROM barcode b JOIN food f ON f.id = b.food_id
            WHERE b.food_id = (SELECT food_id FROM barcode GROUP BY food_id HAVING count(*) > 1 LIMIT 1)
            """)
        #expect(pairs.count > 1)
        for pair in pairs {
            let found = try #require(await db.product(barcode: "00" + pair[0]))  // leading zeros don't matter
            #expect(found.summary.sourceID == pair[1])
        }
        #expect(await db.product(barcode: "999999999999") == nil)
    }
}

import SQLite3

/// Tiny read-only SQLite helper for tests.
enum SQLiteProbe {
    static func rows(_ url: URL, _ sql: String) throws -> [[String]] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw ProbeError() }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw ProbeError() }
        defer { sqlite3_finalize(stmt) }
        var out: [[String]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(stmt)).map { String(cString: sqlite3_column_text(stmt, $0)) })
        }
        return out
    }

    struct ProbeError: Error {}
}
