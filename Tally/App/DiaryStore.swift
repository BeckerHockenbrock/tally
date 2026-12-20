import Foundation
import SwiftData

/// Where the diary is stored. It lives in the App Group folder so the widgets can use it too.
///
/// SwiftData puts its default store in the App Group folder by itself once the app has the App Groups
/// entitlement, which would leave an existing diary behind. So the store's location is set here, and a
/// diary from before widgets is copied over once. The old files are kept as a backup.
enum DiaryStore {
    static let schema = Schema([LogEntry.self, UserFood.self, SavedMeal.self, BodyEntry.self])
    static let fileName = "default.store"
    /// SQLite keeps recent writes in these files next to the store until it checkpoints.
    static let sidecars = ["", "-wal", "-shm"]

    /// The app's diary, shared by the scene, App Intents and notification actions (which can run with no scene).
    static let shared = container()

    static func container() -> ModelContainer {
        let url = storeURL()
        do {
            return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        } catch {
            fatalError("Couldn't open the diary at \(url.path): \(error)")
        }
    }

    /// The App Group store, after moving an older diary into it. Without the App Group (an unsigned build),
    /// the store stays where it always was.
    static func storeURL(fileManager: FileManager = .default) -> URL {
        let old = URL.applicationSupportDirectory.appending(path: fileName)
        guard let group = AppGroup.containerURL else { return old }
        let new = group.appending(path: "Library/Application Support/\(fileName)")
        do {
            try moveIfNeeded(from: old, to: new, fileManager: fileManager)
        } catch {
            // Opening the old store beats showing an empty diary; the copy is tried again next launch.
            print("DiaryStore: couldn't copy the diary to the App Group: \(error)")
            return old
        }
        return new
    }

    /// Copies the store at `old` (with its -wal and -shm files) to `new` when `new` doesn't exist yet.
    /// Copies to a temporary name first, so a copy cut short is never mistaken for the diary.
    static func moveIfNeeded(from old: URL, to new: URL, fileManager: FileManager = .default) throws {
        guard !fileManager.fileExists(atPath: new.path), fileManager.fileExists(atPath: old.path) else { return }
        let dir = new.deletingLastPathComponent()
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let staging = dir.appending(path: "migrating-\(UUID().uuidString)")
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        for suffix in sidecars {
            let from = URL(filePath: old.path + suffix)
            guard fileManager.fileExists(atPath: from.path) else { continue }
            try fileManager.copyItem(at: from, to: staging.appending(path: new.lastPathComponent + suffix))
        }
        // The sidecars go first and the store last, so the store only appears once it's complete.
        for suffix in sidecars.reversed() {
            let from = staging.appending(path: new.lastPathComponent + suffix)
            guard fileManager.fileExists(atPath: from.path) else { continue }
            try fileManager.moveItem(at: from, to: URL(filePath: new.path + suffix))
        }
    }
}
