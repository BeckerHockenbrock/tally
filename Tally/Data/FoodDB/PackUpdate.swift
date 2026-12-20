import Foundation

/// Finds out whether a newer grocery pack has been published than the one this build of Tally came with.
/// scripts/publish_branded.sh puts the pack's manifest next to the pack in its GitHub release, so a new pack can
/// be offered without a new build. Releases from before that have no manifest (404), which means "nothing new".
enum PackUpdate {
    static let url = URL(string: "https://github.com/BeckerHockenbrock/tally/releases/latest/download/branded_pack.json")!
    static let publishedKey = "brandedPack.published"
    static let checkedKey = "brandedPack.checkedAt"
    /// At most about once a day.
    static let interval: TimeInterval = 20 * 3600

    /// The manifest to offer: the published one when it's newer and this build can read it, else the bundled one.
    static func best(bundled: BrandedPackManifest?, published: BrandedPackManifest?) -> BrandedPackManifest? {
        guard let bundled else { return nil }
        guard let published, published.isValid, published.schemaVersion == bundled.schemaVersion,
              isNewer(published.release, than: bundled.release) else { return bundled }
        return published
    }

    /// "2026-10-29.10" is newer than "2026-10-29.9", which is newer than "2026-10-29".
    static func isNewer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    static func isDue(now: Date, defaults: UserDefaults = .standard) -> Bool {
        guard let last = defaults.object(forKey: checkedKey) as? Date else { return true }
        // A clock set back shouldn't stop checks for good.
        return abs(now.timeIntervalSince(last)) >= interval
    }

    static func loadPublished(defaults: UserDefaults = .standard) -> BrandedPackManifest? {
        defaults.data(forKey: publishedKey).flatMap { try? JSONDecoder().decode(BrandedPackManifest.self, from: $0) }
    }

    /// Asks for the newest manifest and keeps it. Returns it, or nil when there's none or it isn't time yet. Without
    /// a connection it isn't counted as a check, so the next chance tries again.
    @MainActor
    static func check(now: Date = .now, defaults: UserDefaults = .standard,
                      fetch: (URL) async throws -> (Data, URLResponse) = { try await session.data(from: $0) })
        async -> BrandedPackManifest? {
        guard isDue(now: now, defaults: defaults), let (data, response) = try? await fetch(url),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        // A server having trouble isn't an answer either.
        guard status < 500 else { return nil }
        defaults.set(now, forKey: checkedKey)
        guard status == 200, let manifest = try? JSONDecoder().decode(BrandedPackManifest.self, from: data),
              manifest.isValid else { return nil }
        defaults.set(data, forKey: publishedKey)
        return manifest
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15  // a background refresh gets about 30 seconds in all
        return URLSession(configuration: config)
    }()
}

extension BrandedPackManifest {
    /// The release goes into a URL and the size into a free-space check, so a damaged manifest is turned away.
    var isValid: Bool {
        release.wholeMatch(of: /\d{4}-\d{2}-\d{2}(\.\d+)?/) != nil && bytes > 0 && foods > 0
            && sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil
    }
}
