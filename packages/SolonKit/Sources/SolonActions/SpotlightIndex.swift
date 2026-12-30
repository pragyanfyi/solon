import CoreServices
import Foundation
import Synchronization

/// What a search needs from the system, so tests can use made-up files.
protocol FileIndex: Sendable {
    /// Paths matching a Spotlight query, most recently changed first.
    func paths(matching predicate: String, in folders: [URL]) async throws -> [String]
    /// Nil when the file is hidden or no longer exists.
    func details(for path: String) -> FileDetails?
}

struct FileDetails: Sendable {
    var modified: Date?
    var lastUsed: Date?
    var kind: String?
}

/// Asks Spotlight through `MDQuery`.
///
/// `NSMetadataQuery` is as fast for rare words, but for common ones it took 10 to 50 % longer
/// to read the paths.
///
/// After some seconds without searches Spotlight needs about 0.15 ms per match, so a word
/// with thousands of matches can take over a second. Searching fewer folders helps.
struct SpotlightIndex: FileIndex {
    func paths(matching predicate: String, in folders: [URL]) async throws -> [String] {
        let run = SpotlightRun()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                run.start(predicate, in: folders, continuation)
            }
        } onCancel: {
            run.cancel()
        }
    }

    func details(for path: String) -> FileDetails? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isHiddenKey]
        guard let values = try? URL(filePath: path).resourceValues(forKeys: keys),
            values.isHidden != true
        else { return nil }
        // Both at once, because each call is a round trip to Spotlight.
        let names = [kMDItemLastUsedDate, kMDItemKind] as CFArray
        let attributes =
            MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttributes($0, names) }
            as? [String: Any]
        return FileDetails(
            modified: values.contentModificationDate,
            lastUsed: attributes?[kMDItemLastUsedDate as String] as? Date,
            kind: attributes?[kMDItemKind as String] as? String)
    }
}

/// One Spotlight query, from start to finish or cancellation.
///
/// Unchecked because everything except `isCancelled` is only used on `queue`.
private final class SpotlightRun: @unchecked Sendable {
    typealias Continuation = CheckedContinuation<[String], any Error>

    /// Reading every path for a word like "index" takes seconds, because it matches tens of
    /// thousands of files, mostly in `node_modules`. The most recently changed are read
    /// first, so an older file with such a name can be missed. Searching fewer folders finds it.
    private static let maximumPaths = 10_000

    private let queue = DispatchQueue(label: "solon.file-search", qos: .userInitiated)
    private let isCancelled = Mutex(false)
    private var continuation: Continuation?
    private var query: MDQuery?
    private var observer: (any NSObjectProtocol)?

    func start(_ predicate: String, in folders: [URL], _ continuation: Continuation) {
        queue.async {
            self.continuation = continuation
            guard !self.isCancelled.withLock({ $0 }) else {
                return self.finish(.failure(CancellationError()))
            }
            let newestFirst = [kMDItemFSContentChangeDate] as CFArray
            guard let query = MDQueryCreate(nil, predicate as CFString, nil, newestFirst) else {
                return self.finish(.failure(FileSearchError.unavailable))
            }
            self.query = query
            MDQuerySetSortOptionFlagsForAttribute(
                query, kMDItemFSContentChangeDate, kMDQueryReverseSortOrderFlag.rawValue)
            MDQuerySetSearchScope(query, folders.map(\.path) as CFArray, 0)
            MDQuerySetDispatchQueue(query, self.queue)
            self.observer = NotificationCenter.default.addObserver(
                forName: Notification.Name(kMDQueryDidFinishNotification as String),
                object: query, queue: nil
            ) { _ in
                // Keeps the run alive until `finish` removes the observer.
                self.queue.async { self.collect() }
            }
            if !MDQueryExecute(query, 0) {
                self.finish(.failure(FileSearchError.unavailable))
            }
        }
    }

    /// Also ends a `collect` that is already running.
    func cancel() {
        isCancelled.withLock { $0 = true }
        queue.async { self.finish(.failure(CancellationError())) }
    }

    private func collect() {
        guard let query else { return }
        MDQueryDisableUpdates(query)
        let count = min(MDQueryGetResultCount(query), Self.maximumPaths)
        var paths: [String] = []
        paths.reserveCapacity(count)
        for index in 0..<count {
            guard !isCancelled.withLock({ $0 }) else {
                return finish(.failure(CancellationError()))
            }
            guard let pointer = MDQueryGetResultAtIndex(query, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(pointer).takeUnretainedValue()
            if let path = MDItemCopyAttribute(item, kMDItemPath) as? String { paths.append(path) }
        }
        finish(.success(paths))
    }

    /// Safe to call twice: only the first call resumes the caller.
    private func finish(_ result: Result<[String], any Error>) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let query { MDQueryStop(query) }
        query = nil
        continuation?.resume(with: result)
        continuation = nil
    }
}
