import Foundation
import GeoCore
import MapBuilder
import Regions

/// Builds a map on the phone: downloads the Geofabrik region files the area needs, then builds only the
/// blocks of the area. The blocks are small (zoom 11, about 10 km), so a build holds a few tens of megabytes and not the gigabyte a
/// block of the Mac's grid takes; the downloaded region files are removed afterwards, as the phone has little room to spare.
/// An area that needs several region files gets a few of them at once (see `SourceManager.maxConcurrentDownloads`).
public actor GeofabrikPhoneBuilder: PhoneMapBuilding {
    /// The block grid of maps built on the phone (the Mac's is 8).
    public static let blockZoom = 11
    /// The margin cut round a block so that things near its edge are whole, in degrees (about 2 km).
    public static let margin = 0.02

    private let cacheDirectory: URL
    private let downloader: any Downloader
    private let userAgent: String
    private let removesSources: Bool
    private let staleAfter: TimeInterval
    private let indexURL: URL
    private let maxConcurrentDownloads: Int

    /// What a plan found out, kept until the user starts it.
    private struct Prepared {
        var regions: [SourceRegion]
        var downloadPlan: DownloadPlan
    }
    /// The plan that was made last: a user starts the latest one, so older plans are dropped and the memory is bounded.
    private var prepared: [UUID: Prepared] = [:]

    /// - Parameters:
    ///   - cacheDirectory: Where the region files are kept while they are used.
    ///   - userAgent: Names the app to the servers; an app passes its own name.
    ///   - downloader: The network, or `nil` for `URLSession` with `userAgent`.
    ///   - removesSources: Whether the region files are deleted after a build. `false` for a folder the app doesn't own (a test, a shared cache).
    ///   - staleAfter: How old a held file may be, in seconds, before the server is asked if it has changed.
    ///   - indexURL: The region index; Geofabrik's, unless a test serves its own.
    ///   - maxConcurrentDownloads: How many region files are downloaded at once (see `SourceManager.maxConcurrentDownloads`).
    public init(
        cacheDirectory: URL, userAgent: String, downloader: (any Downloader)? = nil, removesSources: Bool = true,
        staleAfter: TimeInterval = 30 * 24 * 3600, indexURL: URL = GeofabrikCatalog.indexURL,
        maxConcurrentDownloads: Int = SourceManager.defaultConcurrentDownloads
    ) {
        self.maxConcurrentDownloads = maxConcurrentDownloads
        self.indexURL = indexURL
        self.cacheDirectory = cacheDirectory
        self.downloader = downloader ?? URLSessionDownloader(userAgent: userAgent)
        self.userAgent = userAgent
        self.removesSources = removesSources
        self.staleAfter = staleAfter
    }

    private var cache: SourceCache { SourceCache(directory: cacheDirectory, staleAfter: staleAfter) }
    private var catalog: GeofabrikCatalog { GeofabrikCatalog(directory: cacheDirectory, downloader: downloader, url: indexURL, staleAfter: staleAfter) }

    public func plan(for area: MapArea) async throws -> PhoneBuildPlan {
        guard area.fitsPhone else {
            let sides = area.sideKilometres
            throw MapDownloadError.areaTooLarge(Int(max(sides.northSouth, sides.westEast).rounded()))
        }
        let index = try await catalog.index()
        let regions = try MapBuilder.requiredRegions(
            area: .box(area.box), blockZoom: Self.blockZoom, margin: Self.margin, in: index, cache: cache)
        guard !regions.isEmpty else { throw MapDownloadError.noSourceCoversArea }
        let downloadPlan = try await SourceManager(cache: cache, downloader: downloader)
            .plan(for: RegionSelection(regions: regions, coveredShare: 1))
        let plan = PhoneBuildPlan(
            regionNames: regions.map(\.name), downloadBytes: downloadPlan.hasUnknownSizes ? nil : downloadPlan.bytesToDownload,
            availableBytes: cache.availableBytes())
        prepared = [plan.id: Prepared(regions: regions, downloadPlan: downloadPlan)]
        return plan
    }

    public func build(_ plan: PhoneBuildPlan, for area: MapArea, into folder: URL, progress: @escaping @Sendable (MapDownloadProgress) -> Void) async throws {
        guard let prepared = prepared[plan.id] else { throw MapDownloadError.noSourceCoversArea }
        defer { self.prepared[plan.id] = nil }
        progress(MapDownloadProgress(phase: .downloading, fraction: prepared.downloadPlan.needsDownload ? 0 : 1))
        // The region files, with the progress of the bytes of all of them together.
        let totals = ProgressTotals(plan: prepared.downloadPlan)
        let throttle = ProgressThrottle()
        let manager = SourceManager(cache: cache, downloader: downloader, maxConcurrentDownloads: maxConcurrentDownloads)
        _ = try await manager.fetch(prepared.downloadPlan) { region, bytes, _ in
            totals.add(region: region, bytes: bytes) { fraction in
                if throttle.shouldReport(fraction) { progress(MapDownloadProgress(phase: .downloading, fraction: fraction)) }
            }
        }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        let request = BlockRequest(
            area: .box(area.box), output: folder, blockZoom: Self.blockZoom, jobs: 1, margin: Self.margin, profile: .full,
            cacheDirectory: cacheDirectory)
        progress(MapDownloadProgress(phase: .building, fraction: 0))
        _ = try await MapBuilder.buildRegion(
            request, catalog: catalog, downloader: downloader, userAgent: userAgent,
            onProgress: { state in progress(MapDownloadProgress(phase: .building, fraction: state.fraction)) })
        if removesSources {
            for region in prepared.regions { try? cache.remove(regionID: region.id) }
        }
    }

    /// Adds up the bytes of several files as they arrive.
    ///
    /// `@unchecked Sendable`: the downloads of the files report from their own threads at the same time, and all state is behind `lock`.
    private final class ProgressTotals: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [String: Int64] = [:]
        private let total: Int64

        init(plan: DownloadPlan) {
            total = plan.items.reduce(0) { $0 + ($1.action == .useCached ? 0 : ($1.size ?? 0)) }
        }

        /// Notes the bytes of a file and calls `report` with the share of all bytes that are held. `report` runs under the lock, so
        /// the shares are passed on in the order they were added up (a later report of one file cannot be overtaken by an earlier sum);
        /// it must not call this again.
        func add(region: String, bytes: Int64, report: (Double?) -> Void) {
            lock.lock()
            defer { lock.unlock() }
            held[region] = bytes
            report(total > 0 ? min(Double(held.values.reduce(0, +)) / Double(total), 1) : nil)
        }
    }
}
