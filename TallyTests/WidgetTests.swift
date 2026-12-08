import Foundation
import Testing
@testable import Tally

/// What the widgets read (today's snapshot) and moving the diary into the App Group.
final class WidgetTests {
    private let cal = Calendar(identifier: .gregorian)
    private var dirs: [URL] = []

    deinit {
        for dir in dirs { try? FileManager.default.removeItem(at: dir) }
    }

    private func snapshot(day: Date) -> WidgetSnapshot {
        WidgetSnapshot(day: cal.startOfDay(for: day), kcal: 1500, eaten: .init(protein: 100, carbs: 150, fat: 50),
                       kcalGoal: 2600, macroGoals: .init(protein: 160, carbs: 280, fat: 90),
                       nextKcalGoal: 2100, nextMacroGoals: .init(protein: 130, carbs: 230, fat: 70))
    }

    @Test func sameDayKeepsTheNumbers() {
        let noon = DateComponents(calendar: cal, year: 2026, month: 12, day: 7, hour: 12).date!
        let s = snapshot(day: noon)
        #expect(s.on(noon.addingTimeInterval(3 * 3600), calendar: cal) == s)
        #expect(s.left == 1100)
        #expect(!s.isOver)
    }

    @Test func nextDayStartsEmptyWithTheNextGoals() {
        let noon = DateComponents(calendar: cal, year: 2026, month: 12, day: 7, hour: 12).date!
        let s = snapshot(day: noon)
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: noon))!
        let next = s.on(midnight, calendar: cal)
        #expect(next.day == midnight)
        #expect(next.kcal == 0)
        #expect(next.eaten == .zero)
        #expect(next.kcalGoal == 2100)
        #expect(next.macroGoals == s.nextMacroGoals)
        // Days later it's still an empty day with the next day's goals.
        #expect(s.on(midnight.addingTimeInterval(3 * 86400), calendar: cal).kcalGoal == 2100)
    }

    @Test func overAndProgress() {
        var s = snapshot(day: .now)
        s.kcal = 2900
        #expect(s.isOver)
        #expect(s.left == -300)
        #expect(s.progress == 1)
        s.kcalGoal = 0
        #expect(s.progress == 0)
    }

    @Test func saveOnlyReportsChanges() throws {
        let suite = "WidgetTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let s = snapshot(day: .now)
        #expect(WidgetSnapshot.load(from: defaults) == nil)
        #expect(s.save(to: defaults))
        #expect(!s.save(to: defaults))
        #expect(WidgetSnapshot.load(from: defaults) == s)
        var changed = s
        changed.kcal += 100
        #expect(changed.save(to: defaults))
        #expect(WidgetSnapshot.load(from: defaults) == changed)
    }

    // MARK: Moving the diary to the App Group

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "DiaryStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dirs.append(dir)
        return dir
    }

    @Test func movesStoreAndSidecars() throws {
        let dir = try tempDir()
        let old = dir.appending(path: "old/default.store"), new = dir.appending(path: "group/Library/default.store")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        for suffix in ["", "-wal", "-shm"] {
            try Data("data\(suffix)".utf8).write(to: URL(filePath: old.path + suffix))
        }
        try DiaryStore.moveIfNeeded(from: old, to: new)
        for suffix in ["", "-wal", "-shm"] {
            #expect(try Data(contentsOf: URL(filePath: new.path + suffix)) == Data("data\(suffix)".utf8))
            // The old files stay as a backup.
            #expect(FileManager.default.fileExists(atPath: old.path + suffix))
        }
        // No leftover staging folder.
        let left = try FileManager.default.contentsOfDirectory(atPath: new.deletingLastPathComponent().path)
        #expect(Set(left) == ["default.store", "default.store-wal", "default.store-shm"])
    }

    @Test func doesNotOverwriteAnExistingGroupStore() throws {
        let dir = try tempDir()
        let old = dir.appending(path: "old.store"), new = dir.appending(path: "new.store")
        try Data("old".utf8).write(to: old)
        try Data("new".utf8).write(to: new)
        try DiaryStore.moveIfNeeded(from: old, to: new)
        #expect(try Data(contentsOf: new) == Data("new".utf8))
    }

    @Test func nothingToMove() throws {
        let dir = try tempDir()
        let new = dir.appending(path: "group/default.store")
        try DiaryStore.moveIfNeeded(from: dir.appending(path: "missing.store"), to: new)
        #expect(!FileManager.default.fileExists(atPath: new.path))
    }

    @Test func storeWithoutSidecars() throws {
        let dir = try tempDir()
        let old = dir.appending(path: "old.store"), new = dir.appending(path: "group/new.store")
        try Data("old".utf8).write(to: old)
        try DiaryStore.moveIfNeeded(from: old, to: new)
        #expect(try Data(contentsOf: new) == Data("old".utf8))
        #expect(!FileManager.default.fileExists(atPath: new.path + "-wal"))
    }
}
