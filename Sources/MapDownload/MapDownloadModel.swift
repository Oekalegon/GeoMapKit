import Foundation
import GeoCore
import MapLibrary
import Observation
import Regions

/// Gets a map for an area into a ``MapLibrary``: the library first, then a ready-made map from a server, and when there is none, a build
/// on the phone from OpenStreetMap data. Nothing big is downloaded before ``start()``: ``prepare(_:)`` only asks.
///
/// An app shows ``state``: the plan (with sizes and free space) in ``State/ready(_:)``, a progress bar in ``State/running(_:)``, and the
/// end in ``State/done(mapName:)`` or ``State/failed(_:)``. One download runs at a time.
@MainActor
@Observable
public final class MapDownloadModel {
    public enum State: Equatable {
        case idle
        /// Looking for where to get the map.
        case planning
        /// A map in the library already covers the area; it is selected.
        case alreadyCovered(mapName: String)
        /// What it would take, waiting for the user's yes.
        case ready(MapDownloadPlan)
        /// Downloading or building.
        case running(MapDownloadProgress)
        /// The map is in the library and selected.
        case done(mapName: String)
        /// Why it did not work, worded for the user.
        case failed(String)
    }

    public private(set) var state: State = .idle
    /// Why the server could not be asked for a ready-made map in the last ``prepare(_:)``, or `nil`. The download went on with a build on
    /// the phone; an app can say that the check failed (no network, a bad index).
    public private(set) var hostedLookupError: (any Error)?

    private let library: MapLibrary
    private let hosted: any HostedMapCatalog
    private let phone: any PhoneMapBuilding
    private let downloader: any Downloader
    private let builtDirectory: URL
    private var task: Task<Void, Never>?
    private var plan: MapDownloadPlan?

    /// - Parameters:
    ///   - library: Where the map goes.
    ///   - hosted: The server's ready-made maps.
    ///   - phone: The build on the phone.
    ///   - downloader: The network, for a ready-made map.
    ///   - builtDirectory: Where maps built on the phone are kept: a folder for each map. An app chooses the device's own storage, not
    ///     iCloud, so a run has its map offline.
    public init(
        library: MapLibrary, hosted: any HostedMapCatalog, phone: any PhoneMapBuilding, downloader: any Downloader, builtDirectory: URL
    ) {
        self.library = library
        self.hosted = hosted
        self.phone = phone
        self.downloader = downloader
        self.builtDirectory = builtDirectory
    }

    /// Finds where to get the map for an area and what it takes; downloads nothing. Does nothing while a download runs.
    public func prepare(_ area: MapArea) async {
        guard task == nil else { return }
        state = .planning
        plan = nil
        hostedLookupError = nil
        if let held = library.map(covering: area.box) {
            library.selectedMapID = held.id
            state = .alreadyCovered(mapName: held.name)
            return
        }
        do {
            // The library's own volume is where a ready-made map goes.
            if let map = try await hosted.map(covering: area) {
                ready(MapDownloadPlan(area: area, source: .hosted(map), availableBytes: SourceCache.systemAvailableCapacity(library.mapsDirectory)))
                return
            }
        } catch {
            // A server that can't be asked is no server: the phone builds the map. The reason is kept for the app to show.
            hostedLookupError = error
        }
        do {
            let phonePlan = try await phone.plan(for: area)
            ready(MapDownloadPlan(area: area, source: .phoneBuild(phonePlan)))
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func ready(_ plan: MapDownloadPlan) {
        self.plan = plan
        state = .ready(plan)
    }

    /// Starts the download the user said yes to. Does nothing without a plan, or while a download runs. A download that does not fit in the
    /// free space ends in ``State/failed(_:)`` before anything is downloaded.
    public func start() {
        guard let plan, task == nil else { return }
        if !plan.fits, let needed = plan.downloadBytes, let available = plan.availableBytes {
            state = .failed(MapDownloadError.notEnoughSpace(needed: needed + SourceManager.spareBytes, available: available).localizedDescription)
            return
        }
        let area = plan.area
        state = .running(MapDownloadProgress(phase: .downloading, fraction: nil))
        task = Task { [weak self] in
            guard let self else { return }
            do {
                switch plan.source {
                case .hosted(let map): try await self.downloadHosted(map)
                case .phoneBuild(let phonePlan): try await self.build(phonePlan, area: area)
                }
            } catch is CancellationError {
                self.state = .ready(plan)
            } catch {
                self.state = .failed(error.localizedDescription)
            }
            self.task = nil
        }
    }

    /// Stops a download that is running and goes back to the plan. The region files of a build that were downloaded are kept, so a second
    /// try goes on; a ready-made map that was half downloaded starts again.
    public func cancel() { task?.cancel() }

    /// Back to the start, for a new area. A download that runs is stopped.
    public func reset() {
        task?.cancel()
        task = nil
        plan = nil
        hostedLookupError = nil
        state = .idle
    }

    // MARK: Sources

    /// Shows a progress value, unless the work has already ended: a report that arrives late must not overwrite the end of it.
    private func report(_ progress: MapDownloadProgress) {
        if case .running = state { state = .running(progress) }
    }

    private func downloadHosted(_ map: HostedMap) async throws {
        let part = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gmk")
        defer { try? FileManager.default.removeItem(at: part) }
        let throttle = ProgressThrottle()
        _ = try await downloader.download(from: map.url, to: part, resumeFrom: 0, ifRange: nil) { [weak self] bytes in
            let fraction = map.bytes > 0 ? min(Double(bytes) / Double(map.bytes), 1) : nil
            guard throttle.shouldReport(fraction) else { return }
            Task { @MainActor in self?.report(MapDownloadProgress(phase: .downloading, fraction: fraction)) }
        }
        try Task.checkCancellation()
        // The file has to be the one the index described: a connection that broke leaves a short one.
        let size = Int64((try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? Int) ?? 0)
        guard size == map.bytes else { throw MapDownloadError.incompleteDownload(name: map.name, expected: map.bytes, received: size) }
        let id = try library.install(fileAt: part, named: map.name)
        library.selectedMapID = id
        state = .done(mapName: map.name)
    }

    private func build(_ phonePlan: PhoneBuildPlan, area: MapArea) async throws {
        let folder = uniqueFolder(named: area.name)
        do {
            try await phone.build(phonePlan, for: area, into: folder) { [weak self] progress in
                Task { @MainActor in self?.report(progress) }
            }
            try Task.checkCancellation()
            let result = library.add([folder])
            guard let id = result.maps.first else {
                throw result.errors.first ?? MapDownloadError.emptyResult
            }
            library.selectedMapID = id
            state = .done(mapName: area.name)
        } catch {
            // A half-built map is of no use: the blocks that were done are rebuilt next time, the source files are kept.
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private func uniqueFolder(named name: String) -> URL {
        let safe = MapLibrary.safeName(name)
        var candidate = builtDirectory.appendingPathComponent(safe, isDirectory: true)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) || library.maps.contains(where: { $0.name == candidate.lastPathComponent }) {
            candidate = builtDirectory.appendingPathComponent("\(safe) \(number)", isDirectory: true)
            number += 1
        }
        return candidate
    }
}
