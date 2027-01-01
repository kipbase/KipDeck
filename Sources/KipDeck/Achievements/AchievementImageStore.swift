import AppKit
import CryptoKit
import Foundation

/// On-disk cache for achievement artwork (covers, hero art, icons). The fetcher
/// pulls images once into Application Support so the achievements window can
/// render offline; views fall back to the remote URL when a file is missing.
enum AchievementImageStore {
    // NSCache is thread-safe; the annotation only silences the Sendable check.
    nonisolated(unsafe) private static let memoryCache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 3000
        return cache
    }()

    static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("KipDeck", isDirectory: true)
            .appendingPathComponent("achievements-images", isDirectory: true)
    }

    static func localURL(for remote: URL) -> URL {
        let digest = SHA256.hash(data: Data(remote.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directoryURL.appendingPathComponent(name).appendingPathExtension("img")
    }

    static func hasFile(for remote: URL) -> Bool {
        FileManager.default.fileExists(atPath: localURL(for: remote).path)
    }

    /// Memory cache first, then the on-disk copy. Returns nil when the image
    /// has not been downloaded yet.
    static func cachedImage(for remote: URL) -> NSImage? {
        let key = remote as NSURL
        if let cached = memoryCache.object(forKey: key) { return cached }
        let file = localURL(for: remote)
        guard FileManager.default.fileExists(atPath: file.path),
              let image = NSImage(contentsOf: file) else { return nil }
        memoryCache.setObject(image, forKey: key)
        return image
    }

    static func store(data: Data, for remote: URL) {
        let file = localURL(for: remote)
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            if let image = NSImage(data: data) {
                memoryCache.setObject(image, forKey: remote as NSURL)
            }
        } catch {
            // A failed cache write only costs a future network fetch.
        }
    }

    struct DownloadSummary: Sendable {
        var downloaded = 0
        var skipped = 0
        var failed = 0
    }

    /// Downloads every URL that isn't cached yet using a small worker pool.
    static func download(
        urls: [URL],
        concurrency: Int = 32,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) async -> DownloadSummary {
        let pending = urls.filter { !hasFile(for: $0) }
        var summary = DownloadSummary()
        summary.skipped = urls.count - pending.count
        guard !pending.isEmpty else { return summary }
        log("images: downloading \(pending.count) (\(summary.skipped) cached)")

        let session: URLSession = {
            let config = URLSessionConfiguration.ephemeral
            config.httpMaximumConnectionsPerHost = concurrency
            config.timeoutIntervalForRequest = 30
            return URLSession(configuration: config)
        }()

        var index = 0
        while index < pending.count {
            let slice = Array(pending[index..<min(index + concurrency, pending.count)])
            index += concurrency
            let results = await withTaskGroup(of: Bool.self) { group in
                for url in slice {
                    group.addTask {
                        do {
                            var request = URLRequest(url: url)
                            request.timeoutInterval = 30
                            let (data, response) = try await session.data(for: request)
                            guard let http = response as? HTTPURLResponse,
                                  (200..<300).contains(http.statusCode),
                                  !data.isEmpty else { return false }
                            store(data: data, for: url)
                            return true
                        } catch {
                            return false
                        }
                    }
                }
                var ok = 0
                for await success in group where success { ok += 1 }
                return ok
            }
            summary.downloaded += results
            summary.failed += slice.count - results
            if index % 1000 < concurrency {
                log("images: \(min(index, pending.count))/\(pending.count)")
            }
        }
        session.finishTasksAndInvalidate()
        return summary
    }
}
