import FeatureStore
import FeatureStoreBuilder
import Foundation
import Testing
import ToolSupport

@testable import ToolCommands

/// The `world-overview` command, with a tiny ocean file made by hand.
@Suite("World overview command")
struct WorldOverviewCommandTests {
    private let ocean = """
        {"features":[{"properties":{},"geometry":{"type":"Polygon","coordinates":[[[-180,-90],[180,-90],[180,90],[-180,90],[-180,-90]]]}},
        {"properties":{},"geometry":null}]}
        """

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("world-cmd-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("Writes a store that verifies, and reports what was read, skipped and left out")
    func writes() throws {
        let input = try makeFolder()
        try Data(ocean.utf8).write(to: input.appendingPathComponent("ne_50m_ocean.geojson"))
        let output = try makeFolder().appendingPathComponent("world.gmk")
        let report = try ToolRunner.worldOverview(input: input, output: output, builder: WorldOverviewBuilder(storageZoom: 2))
        try FeatureStoreFile(contentsOf: output).verify()
        #expect(report.bytes > 0)
        #expect(report.featuresSkipped == 1)
        let text = ToolRunner.text(for: report)
        #expect(text.contains("World overview:"))
        #expect(text.contains("1 features skipped"))
        #expect(text.contains("not found, left out: ne_50m_coastline.geojson"))
    }

    @Test("A missing input folder, a missing ocean and an output that is a folder are errors")
    func errors() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-\(UUID().uuidString)")
        #expect(throws: ToolError.self) { try ToolRunner.worldOverview(input: missing, output: missing.appendingPathComponent("a.gmk")) }
        let empty = try makeFolder()
        #expect(throws: WorldOverviewError.self) { try ToolRunner.worldOverview(input: empty, output: empty.appendingPathComponent("a.gmk")) }
        try Data(ocean.utf8).write(to: empty.appendingPathComponent("ne_50m_ocean.geojson"))
        #expect(throws: ToolError.self) { try ToolRunner.worldOverview(input: empty, output: empty) }
    }
}
