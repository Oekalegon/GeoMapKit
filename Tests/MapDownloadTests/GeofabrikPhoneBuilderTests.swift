import FeatureStore
import Foundation
import GeoCore
import MapLibrary
import Regions
import Testing

@testable import MapDownload

/// A server in memory: the region index and the region file.
private struct ServingDownloader: Downloader {
    var files: [URL: Data]

    func metadata(of url: URL, ifNoneMatch etag: String?) async throws -> RemoteMetadata {
        guard let data = files[url] else { throw URLError(.fileDoesNotExist) }
        return .info(RemoteFileInfo(size: Int64(data.count), etag: "\"v1\"", lastModified: "Mon, 01 Jan 2026 00:00:00 GMT"))
    }

    func download(from url: URL, to file: URL, resumeFrom offset: Int64, ifRange etag: String?, progress: @Sendable (Int64) -> Void) async throws -> RemoteFileInfo {
        guard let data = files[url] else { throw URLError(.fileDoesNotExist) }
        try data.write(to: file)
        progress(Int64(data.count))
        return RemoteFileInfo(size: Int64(data.count), etag: "\"v1\"", lastModified: "Mon, 01 Jan 2026 00:00:00 GMT")
    }
}

@MainActor
@Suite("GeofabrikPhoneBuilder and the model over it")
struct GeofabrikPhoneBuilderTests {
    private let indexURL = URL(string: "https://download.example.org/index-v1.json")!
    private let pbfURL = URL(string: "https://download.example.org/tiny-latest.osm.pbf")!

    /// The Geofabrik index with one region, "tiny", that covers 8 to 10.5 E and 46 to 49 N.
    private var index: Data {
        Data("""
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"id":"tiny","name":"Tiny","urls":{"pbf":"\(pbfURL.absoluteString)"}},\
        "geometry":{"type":"Polygon","coordinates":[[[8,46],[10.5,46],[10.5,49],[8,49],[8,46]]]}}]}
        """.utf8)
    }

    private struct Setup {
        let builder: GeofabrikPhoneBuilder
        let cache: URL
        let pbf: Data
        let area: MapArea
    }

    private func setup(removesSources: Bool = true) throws -> Setup {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("geomapkit-phone-\(UUID().uuidString)")
        let pbf = try TinyPBF.make()
        let downloader = ServingDownloader(files: [indexURL: index, pbfURL: pbf])
        let builder = GeofabrikPhoneBuilder(
            cacheDirectory: cache, userAgent: "test", downloader: downloader, removesSources: removesSources, indexURL: indexURL)
        let area = try #require(MapArea.around(Coordinate(latitude: 47.5, longitude: 9.5), radiusKilometres: 4, name: "Tiny town"))
        return Setup(builder: builder, cache: cache, pbf: pbf, area: area)
    }

    @Test("the plan names the regions an area needs and what would be downloaded, and downloads nothing")
    func plan() async throws {
        let s = try setup()
        defer { try? FileManager.default.removeItem(at: s.cache) }
        let plan = try await s.builder.plan(for: s.area)
        #expect(plan.regionNames == ["Tiny"])
        #expect(plan.downloadBytes == Int64(s.pbf.count))
        #expect(!FileManager.default.fileExists(atPath: s.cache.appendingPathComponent("tiny.osm.pbf").path))
    }

    @Test("an area that is too big, or that no region covers, is refused in the plan")
    func planRefusals() async throws {
        let s = try setup()
        defer { try? FileManager.default.removeItem(at: s.cache) }
        let huge = MapArea(name: "Huge", box: BoundingBox(south: 46, west: 8, north: 48.5, east: 8.5))
        await #expect(throws: MapDownloadError.areaTooLarge(278)) { _ = try await s.builder.plan(for: huge) }
        let sea = try #require(MapArea.around(Coordinate(latitude: 0, longitude: -30), radiusKilometres: 5, name: "Sea"))
        await #expect(throws: MapDownloadError.noSourceCoversArea) { _ = try await s.builder.plan(for: sea) }
    }

    @Test("a build downloads the region file, builds the blocks of the area into the folder, and deletes the region file")
    func build() async throws {
        let s = try setup()
        let folder = s.cache.deletingLastPathComponent().appendingPathComponent("geomapkit-built-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: s.cache); try? FileManager.default.removeItem(at: folder) }
        let plan = try await s.builder.plan(for: s.area)
        let reports = ProgressLog()
        try await s.builder.build(plan, for: s.area, into: folder) { reports.add($0) }
        let set = try StoreSet(manifestURL: folder.appendingPathComponent("manifest.json"))
        #expect(set.manifest.blockZoom == GeofabrikPhoneBuilder.blockZoom && !set.manifest.blocks.isEmpty)
        #expect(set.manifest.blocks.allSatisfy { $0.sources.first?.regionID == "tiny" })
        #expect(!FileManager.default.fileExists(atPath: s.cache.appendingPathComponent("tiny.osm.pbf").path))
        let seen = reports.all
        #expect(seen.first?.phase == .downloading && seen.contains { $0.phase == .building })
        #expect(seen.filter { $0.phase == .downloading }.contains { $0.fraction == 1 })
        // The plan is used up.
        await #expect(throws: MapDownloadError.noSourceCoversArea) { try await s.builder.build(plan, for: s.area, into: folder) { _ in } }
    }

    @Test("the region files are kept when the app does not own the folder")
    func keepsSources() async throws {
        let s = try setup(removesSources: false)
        let folder = s.cache.deletingLastPathComponent().appendingPathComponent("geomapkit-built-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: s.cache); try? FileManager.default.removeItem(at: folder) }
        let plan = try await s.builder.plan(for: s.area)
        try await s.builder.build(plan, for: s.area, into: folder) { _ in }
        #expect(FileManager.default.fileExists(atPath: s.cache.appendingPathComponent("tiny.osm.pbf").path))
        // A second plan finds the file held: nothing to download.
        let again = try await s.builder.plan(for: s.area)
        #expect(again.downloadBytes == 0)
    }

    @Test("an area over two regions downloads both files at once, and the bar counts them together", .timeLimit(.minutes(1)))
    func twoRegions() async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("geomapkit-phone-\(UUID().uuidString)")
        let folder = cache.deletingLastPathComponent().appendingPathComponent("geomapkit-built-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache); try? FileManager.default.removeItem(at: folder) }
        let eastURL = URL(string: "https://download.example.org/east-latest.osm.pbf")!
        func feature(_ id: String, _ url: URL, _ west: Double, _ east: Double) -> String {
            """
            {"type":"Feature","properties":{"id":"\(id)","name":"\(id)","urls":{"pbf":"\(url.absoluteString)"}},\
            "geometry":{"type":"Polygon","coordinates":[[[\(west),46],[\(east),46],[\(east),49],[\(west),49],[\(west),46]]]}}
            """
        }
        let both = Data(
            "{\"type\":\"FeatureCollection\",\"features\":[\(feature("west", pbfURL, 8, 9.5)),\(feature("east", eastURL, 9.5, 10.5))]}".utf8)
        let pbf = try TinyPBF.make()
        let downloader = TogetherDownloader(
            files: ServingDownloader(files: [indexURL: both, pbfURL: pbf, eastURL: pbf]), meeting: Meeting(of: 2))
        let builder = GeofabrikPhoneBuilder(cacheDirectory: cache, userAgent: "test", downloader: downloader, indexURL: indexURL)
        let area = try #require(MapArea.around(Coordinate(latitude: 47.5, longitude: 9.5), radiusKilometres: 4, name: "Border town"))
        // The index is fetched with the same downloader, so only the region files wait for each other.
        let plan = try await builder.plan(for: area)
        #expect(plan.regionNames.sorted() == ["east", "west"])
        let reports = ProgressLog()
        try await builder.build(plan, for: area, into: folder) { reports.add($0) }
        let fractions = reports.all.filter { $0.phase == .downloading }.compactMap(\.fraction)
        #expect(fractions == fractions.sorted() && fractions.last == 1)
        #expect(fractions.contains(0.5), "one file of two equal ones")
    }

    @Test("only the latest plan can be built")
    func latestPlanOnly() async throws {
        let s = try setup()
        let folder = s.cache.deletingLastPathComponent().appendingPathComponent("geomapkit-built-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: s.cache); try? FileManager.default.removeItem(at: folder) }
        let first = try await s.builder.plan(for: s.area)
        _ = try await s.builder.plan(for: s.area)
        await #expect(throws: MapDownloadError.noSourceCoversArea) { try await s.builder.build(first, for: s.area, into: folder) { _ in } }
    }

    @Test("the model gets a map for an area end to end: plan, download, build, and the map is in the library and covers the area")
    func modelEndToEnd() async throws {
        let s = try setup()
        let (library, _) = try MapTestSupport.library()
        let built = s.cache.deletingLastPathComponent().appendingPathComponent("geomapkit-built-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: s.cache); try? FileManager.default.removeItem(at: built) }
        let model = MapDownloadModel(
            library: library, hosted: URLSessionHostedMapCatalog(indexURL: nil, userAgent: "test"), phone: s.builder,
            downloader: ServingDownloader(files: [:]), builtDirectory: built)
        await model.prepare(s.area)
        guard case .ready(let plan) = model.state, case .phoneBuild = plan.source else { Issue.record("a build is planned: \(model.state)"); return }
        #expect(plan.downloadBytes == Int64(s.pbf.count) && model.hostedLookupError == nil)
        model.start()
        for _ in 0..<1500 { if case .running = model.state { try await Task.sleep(for: .milliseconds(10)) } else { break } }
        #expect(model.state == .done(mapName: "Tiny town"))
        let item = try #require(library.selectedMap)
        #expect(item.name == "Tiny town" && item.kind == .blocks)
        #expect(try library.open(item).bounds != nil)
    }
}

/// Holds each caller until as many have arrived as were asked for.
private actor Meeting {
    private var missing: Int
    init(of count: Int) { missing = count }

    func arrive() async throws {
        missing -= 1
        while missing > 0 { try await Task.sleep(for: .milliseconds(2)) }
    }
}

/// Serves the region files only when both are being downloaded: a builder that takes them one after another gets stuck.
private struct TogetherDownloader: Downloader {
    let files: ServingDownloader
    let meeting: Meeting

    func metadata(of url: URL, ifNoneMatch etag: String?) async throws -> RemoteMetadata {
        try await files.metadata(of: url, ifNoneMatch: etag)
    }

    func download(from url: URL, to file: URL, resumeFrom offset: Int64, ifRange etag: String?, progress: @Sendable (Int64) -> Void) async throws -> RemoteFileInfo {
        if url.lastPathComponent.hasSuffix(".osm.pbf") { try await meeting.arrive() }
        return try await files.download(from: url, to: file, resumeFrom: offset, ifRange: etag, progress: progress)
    }
}

/// Collects progress reports from a build.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [MapDownloadProgress] = []
    func add(_ report: MapDownloadProgress) { lock.lock(); reports.append(report); lock.unlock() }
    var all: [MapDownloadProgress] { lock.lock(); defer { lock.unlock() }; return reports }
}
