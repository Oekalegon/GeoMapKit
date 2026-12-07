import Foundation

/// Finds out which source files an area needs, tells what it would take to get them, and gets them.
///
/// The work is in two steps so that nothing big is downloaded without a yes:
///
/// 1. ``plan(for:)`` looks at the cache and asks the server small questions (the size of a missing file, whether an old file
///    has changed). It downloads nothing.
/// 2. ``fetch(_:progress:)`` downloads what the plan says, after the caller has shown the plan and been told to go on. A few files
///    are downloaded at once (``maxConcurrentDownloads``), because Geofabrik limits the speed of each connection.
///
/// A file in the cache is asked about again only when it is older than the cache's time limit (30 days by default), and then
/// with its `ETag`, so an unchanged file costs one small request. A file that cannot be checked (no network) is still used,
/// and the plan says why. Downloads go to a part file, continue where an interrupted one stopped, and are put in place only
/// when they have the size the server gave.
///
/// The manager is an actor, but its calls suspend while the network works, so two calls can overlap. A region that is being
/// downloaded is claimed: a second ``fetch(_:progress:)`` that needs it fails with ``SourceError/alreadyDownloading(region:)``
/// instead of writing to the same part file. Between processes the folder's download lock (``SourceCache/lockDownloads()``)
/// does the same: a second process that wants to download fails with ``SourceError/cacheBusy``.
public actor SourceManager {
    /// The cache.
    public nonisolated let cache: SourceCache
    /// How many files ``fetch(_:progress:)`` downloads at once: from 1 to ``concurrentDownloadsLimit``.
    public nonisolated let maxConcurrentDownloads: Int
    private let downloader: any Downloader
    /// The regions whose files are being downloaded now.
    private var active: Set<String> = []

    /// Creates a manager.
    ///
    /// - Parameters:
    ///   - cache: The cache folder.
    ///   - downloader: The network.
    ///   - maxConcurrentDownloads: How many files are downloaded at once. A number outside 1 to ``concurrentDownloadsLimit``
    ///     is brought into that range.
    public init(cache: SourceCache, downloader: any Downloader, maxConcurrentDownloads: Int = SourceManager.defaultConcurrentDownloads) {
        self.cache = cache
        self.maxConcurrentDownloads = min(max(maxConcurrentDownloads, 1), Self.concurrentDownloadsLimit)
        self.downloader = downloader
    }

    /// How many files are downloaded at once unless the caller says otherwise.
    public static let defaultConcurrentDownloads = 2
    /// The most files that are ever downloaded at once. Geofabrik is a free service that states no limit, so this stays small.
    public static let concurrentDownloadsLimit = 3

    /// The free space to keep beyond the files themselves, in bytes, so that a download does not fill the volume.
    public static let spareBytes: Int64 = 256 * 1024 * 1024

    private func claim(_ ids: [String]) throws {
        if let busy = ids.first(where: active.contains) { throw SourceError.alreadyDownloading(region: busy) }
        active.formUnion(ids)
    }

    /// Makes the plan for a selection of regions. Only the network questions described above are asked.
    ///
    /// - Parameter selection: The regions an area needs (see `RegionIndex.regions(covering:)`).
    /// - Returns: The plan, with one item per region in the order of the selection.
    /// - Throws: The downloader's error if the server cannot be asked about a file that is not in the cache (its size is needed),
    ///   or a file error.
    public func plan(for selection: RegionSelection) async throws -> DownloadPlan {
        var items: [PlanItem] = []
        for region in selection.regions {
            items.append(try await item(for: region))
        }
        return DownloadPlan(items: items, coveredShare: selection.coveredShare)
    }

    private func item(for region: SourceRegion) async throws -> PlanItem {
        let (status, record) = cache.status(ofRegionID: region.id)
        switch status {
        case .current:
            return PlanItem(region: region, action: .useCached, size: record?.size)
        case .stale:
            guard let record else { return PlanItem(region: region, action: .useCached, size: nil) }
            do {
                switch try await downloader.metadata(of: region.pbfURL, ifNoneMatch: record.etag) {
                case .notModified:
                    try cache.markChecked(regionID: region.id)
                    return PlanItem(region: region, action: .useCached, size: record.size)
                case .info(let info):
                    // A server that sends no `ETag`: the same size and modification time mean the same file.
                    if record.etag == nil, info.size == record.size, info.lastModified == record.lastModified, info.lastModified != nil {
                        try cache.markChecked(regionID: region.id)
                        return PlanItem(region: region, action: .useCached, size: record.size)
                    }
                    return PlanItem(
                        region: region, action: .update, size: info.size, alreadyDownloaded: resumable(region, info), remote: info)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Offline or the server is down: the old file is better than none.
                return PlanItem(region: region, action: .useCached, size: record.size, checkFailure: "\(error)")
            }
        case .missing, .damaged:
            let metadata = try await downloader.metadata(of: region.pbfURL, ifNoneMatch: nil)
            guard case .info(let info) = metadata else {
                throw SourceError.cacheUnusable("the server answered 'not modified' to a question without an ETag")
            }
            return PlanItem(region: region, action: .download, size: info.size, alreadyDownloaded: resumable(region, info), remote: info)
        }
    }

    /// The bytes of an unfinished download that belong to the file the server has now. They are only continued when the server
    /// gives an `ETag` that is the same: without one, a download starts again from the beginning.
    private func resumable(_ region: SourceRegion, _ info: RemoteFileInfo) -> Int64 {
        guard let partial = cache.partialDownload(regionID: region.id), let etag = info.etag, partial.etag == etag else { return 0 }
        return partial.bytes
    }

    /// Downloads what a plan says and returns the files to cut from.
    ///
    /// The free space is checked first. Up to ``maxConcurrentDownloads`` files are downloaded at once, started in the order of
    /// the plan. If one of them fails, or the task is cancelled, the others in flight are cancelled, no further file is started,
    /// and the call returns after all of them have stopped; their part files stay for a later resume: make a new plan before trying again, because an old plan does not know of those
    /// bytes and starts the files over. Each download goes to a part file and, if it was interrupted earlier and the server's
    /// file has not changed, continues after the bytes that are there. A file replaces the old one only when it is complete.
    ///
    /// - Parameters:
    ///   - plan: The plan, as it was shown to the user.
    ///   - progress: Called with the region's identifier, the bytes of its file held so far and its size (`nil` if unknown). The
    ///     downloads of several files call it at the same time: do not assume that the calls arrive in order or on one thread.
    /// - Returns: The files of all items of the plan, in the order of the plan.
    /// - Throws: ``SourceError/alreadyDownloading(region:)`` if a region is being downloaded by another call,
    ///   ``SourceError/cacheBusy`` if another process is downloading into the folder,
    ///   ``SourceError/notEnoughSpace(needed:available:)`` before anything is downloaded,
    ///   ``SourceError/incompleteDownload(region:expected:received:)`` if a file is short (the part file stays for a later
    ///   resume), the downloader's error (also for a cancelled task, which may or may not be a `CancellationError`), or a file error.
    public func fetch(_ plan: DownloadPlan, progress: @Sendable (String, Int64, Int64?) -> Void = { _, _, _ in }) async throws -> [URL] {
        let needed = plan.bytesToDownload
        if needed > 0, let available = cache.availableBytes(), available < needed + Self.spareBytes {
            throw SourceError.notEnoughSpace(needed: needed + Self.spareBytes, available: available)
        }
        let ids = plan.items.filter { $0.action != .useCached }.map(\.region.id)
        try claim(ids)
        defer { active.subtract(ids) }
        // Another process may be downloading into the same folder: only one at a time.
        let lock = ids.isEmpty ? nil : try cache.lockDownloads()
        defer { lock?.release() }
        // A region that is in the plan twice is downloaded once: two downloads must not write to one part file.
        var seen: Set<String> = []
        let downloads = plan.items.filter { $0.action != .useCached && seen.insert($0.region.id).inserted }
        // The downloads keep `progress` while they run; the group does not return before they have all ended.
        try await withoutActuallyEscaping(progress) { progress in
            try await withThrowingTaskGroup(of: Void.self) { group in
                // An error from `next` leaves the group, which cancels the downloads still running and waits for them.
                // (`waitForAll` would not cancel them.)
                for (index, item) in downloads.enumerated() {
                    if index >= maxConcurrentDownloads { _ = try await group.next() }
                    group.addTask { try await self.download(item, progress: progress) }
                }
                while try await group.next() != nil {}
            }
        }
        return plan.items.map { cache.fileURL(forRegionID: $0.region.id) }
    }

    /// Downloads the file of one item to its part file, continuing an earlier download if the plan says so, and installs it.
    private func download(_ item: PlanItem, progress: @escaping @Sendable (String, Int64, Int64?) -> Void) async throws {
        // Before the part file is touched: a download that is not started must not empty the bytes an earlier one left.
        try Task.checkCancellation()
        let region = item.region
        let keep = item.alreadyDownloaded > 0
        let part = try cache.preparePart(regionID: region.id, etag: item.remote?.etag, keepBytes: keep)
        let offset: Int64 = keep ? (cache.partialDownload(regionID: region.id)?.bytes ?? 0) : 0
        let info = try await downloader.download(
            from: region.pbfURL, to: part, resumeFrom: offset, ifRange: keep ? item.remote?.etag : nil
        ) { progress(region.id, $0, item.size) }
        // The size the server gave with the download counts; the size of the plan is the fallback.
        var received = info
        if received.size == nil { received.size = item.size }
        try cache.install(regionID: region.id, from: region.pbfURL, info: received)
    }
}
