import CryptoKit
import Foundation
import Observation

/// What scripts/build_branded_db.py wrote to Tally/Resources/branded_pack.json for the pack this app expects.
struct BrandedPackManifest: Codable, Hashable, Sendable {
    let release: String
    let schemaVersion: Int
    let foods: Int
    let bytes: Int64
    let sha256: String

    static let bundled: BrandedPackManifest? = Bundle.main.url(forResource: "branded_pack", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? JSONDecoder().decode(BrandedPackManifest.self, from: $0) }

    /// Published as a GitHub Release asset (free hosting), one release per USDA data release.
    var downloadURL: URL {
        URL(string: "https://github.com/BeckerHockenbrock/tally/releases/download/branded-\(release)/branded.sqlite")!
    }
}

/// The downloadable grocery-brand pack: ~390k US products from USDA Branded Foods, for offline search and
/// barcode scans. Downloaded once (resumable), checked against the bundled manifest, then handed to
/// FoodDatabase. Generic and restaurant foods work without it.
@MainActor @Observable
final class BrandedPack {
    static let shared = BrandedPack()

    enum State: Equatable {
        case notInstalled
        case downloading(Double)  // 0...1
        case verifying
        case installed
        case failed(String)
    }

    private(set) var state: State
    /// The pack to offer: the newest published one this build can read, else the one it came with.
    private(set) var manifest = PackUpdate.best(bundled: .bundled, published: PackUpdate.loadPublished())
    private var downloader: PackDownloader?
    private var resumeData: Data?

    nonisolated static var installedURL: URL {
        URL.applicationSupportDirectory.appending(path: "FoodPacks/branded.sqlite")
    }
    private static let releaseKey = "brandedPack.release"

    /// A pack is on disk but it's older than the one on offer, so a download replaces it. Stays
    /// true while that download runs, is checked, or fails, so the card keeps saying "update".
    var isUpdate: Bool {
        manifest != nil && UserDefaults.standard.string(forKey: Self.releaseKey) != manifest?.release
            && FileManager.default.fileExists(atPath: Self.installedURL.path)
    }

    /// The installed pack is older than the one on offer, and nothing is downloading yet.
    var updateAvailable: Bool {
        state == .installed && isUpdate
    }

    private init() {
        state = FileManager.default.fileExists(atPath: Self.installedURL.path) ? .installed : .notInstalled
    }

    /// Looks for a newer published pack (about once a day, and only once a pack is installed). It's offered, never
    /// downloaded by itself.
    func checkForUpdate(now: Date = .now) async {
        guard state == .installed, let published = await PackUpdate.check(now: now) else { return }
        manifest = PackUpdate.best(bundled: .bundled, published: published)
    }

    var sizeDescription: String {
        ByteCountFormatter.string(fromByteCount: manifest?.bytes ?? 0, countStyle: .file)
    }

    func download() {
        guard let manifest else {
            state = .failed("This build doesn't include the pack manifest.")
            return
        }
        if case .downloading = state { return }
        let free = (try? URL.applicationSupportDirectory.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? Int64.max
        guard free > manifest.bytes + 200_000_000 else {
            state = .failed("Not enough free space. The pack needs \(sizeDescription) plus some room to spare.")
            return
        }
        state = .downloading(0)
        let downloader = PackDownloader(
            progress: { [weak self] fraction in
                Task { @MainActor in
                    if case .downloading = self?.state { self?.state = .downloading(fraction) }
                }
            },
            finished: { [weak self] result in
                Task { @MainActor in await self?.finish(result, manifest: manifest) }
            })
        self.downloader = downloader
        downloader.start(url: manifest.downloadURL, resumeData: resumeData)
        resumeData = nil
    }

    func cancel() {
        downloader?.cancel()
    }

    private func finish(_ result: PackDownloader.Result, manifest: BrandedPackManifest) async {
        downloader = nil
        switch result {
        case .failure(let message, let resume):
            resumeData = resume
            state = resume == nil ? .failed(message) : .failed("\(message) Tap Download to resume.")
        case .cancelled(let resume):
            resumeData = resume
            state = FileManager.default.fileExists(atPath: Self.installedURL.path) ? .installed : .notInstalled
        case .success(let file):
            state = .verifying
            let ok = await Task.detached(priority: .userInitiated) {
                Self.verify(file, bytes: manifest.bytes, sha256: manifest.sha256)
            }.value
            guard ok else {
                try? FileManager.default.removeItem(at: file)
                state = .failed("The download was damaged. Tap Download to try again.")
                return
            }
            do {
                try await install(file)
                UserDefaults.standard.set(manifest.release, forKey: Self.releaseKey)
                state = .installed
            } catch {
                state = .failed("Couldn't install the pack: \(error.localizedDescription)")
            }
        }
    }

    private func install(_ file: URL) async throws {
        let target = Self.installedURL
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await FoodDatabase.shared?.setBrandedPack(nil)
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: file, to: target)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true  // re-downloadable; keep it out of iCloud backups
        var url = target
        try? url.setResourceValues(values)
        try await FoodDatabase.shared?.setBrandedPack(target)
    }

    nonisolated private static func verify(_ file: URL, bytes: Int64, sha256: String) -> Bool {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int64(size) == bytes,
              let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == sha256
    }
}

/// One URLSession download with progress and resume data. Callbacks run on URLSession's queue.
final class PackDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    enum Result: Sendable {
        case success(URL)
        case failure(String, resume: Data?)
        case cancelled(resume: Data?)
    }

    private let progress: @Sendable (Double) -> Void
    private let finished: @Sendable (Result) -> Void
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var savedFile: URL?
    private var cancelled = false
    private let lock = NSLock()

    init(progress: @escaping @Sendable (Double) -> Void, finished: @escaping @Sendable (Result) -> Void) {
        self.progress = progress
        self.finished = finished
    }

    func start(url: URL, resumeData: Data?) {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = 60 * 60
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
        lock.withLock {
            self.session = session
            self.task = task
        }
        task.resume()
    }

    func cancel() {
        lock.withLock { cancelled = true }
        task?.cancel(byProducingResumeData: { _ in })  // the resume data also arrives in didCompleteWithError
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temporary file is deleted when this returns, so move it now.
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { return }
        let destination = URL.cachesDirectory.appending(path: "branded.sqlite.download")
        try? FileManager.default.removeItem(at: destination)
        if (try? FileManager.default.moveItem(at: location, to: destination)) != nil {
            lock.withLock { savedFile = destination }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        let (file, wasCancelled) = lock.withLock { (savedFile, cancelled) }
        let resume = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        if wasCancelled {
            finished(.cancelled(resume: resume))
        } else if let error {
            finished(.failure("The download stopped (\(error.localizedDescription)).", resume: resume))
        } else if let file {
            finished(.success(file))
        } else {
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
            finished(.failure("The server answered \(status).", resume: nil))
        }
    }
}
