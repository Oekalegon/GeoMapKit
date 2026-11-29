import Foundation
import GeoCore
import Testing

@testable import FeatureStore

/// A detailed map with an overview under it: which one serves a zoom, and the credits.
@Suite("Layered source")
struct LayeredSourceTests {
    private func file(attribution: String, zoom: Int) throws -> FeatureStoreFile {
        let writer = FeatureStoreWriter(
            storageZoom: zoom, boundingBox: BoundingBox(south: 0, west: 0, north: 1, east: 1), attribution: attribution, classifierVersion: 18)
        return try FeatureStoreFile(data: writer.data())
    }

    @Test("The overview serves a zoom up to the switch zoom, the detailed map above it")
    func chooses() throws {
        let detailed = try file(attribution: "OSM", zoom: 13), overview = try file(attribution: "NE", zoom: 5)
        let layered = LayeredSource(detailed: detailed, overview: overview, switchZoom: 7)
        #expect(layered.source(atZoom: 3).storageZoom == 5)
        #expect(layered.source(atZoom: 7).storageZoom == 5)
        #expect(layered.source(atZoom: 7.1).storageZoom == 13)
        #expect(layered.source(atZoom: 15).storageZoom == 13)
    }

    @Test("Cells, bands and lookups are the detailed map's")
    func detailedIdentity() throws {
        let layered = LayeredSource(detailed: try file(attribution: "OSM", zoom: 13), overview: try file(attribution: "NE", zoom: 5))
        #expect(layered.storageZoom == 13)
        #expect(try layered.file(containing: TileID(zoom: 13, x: 0, y: 0)!) == nil)
    }

    @Test("The credits of both maps are shown once each")
    func credits() throws {
        let both = LayeredSource(detailed: try file(attribution: "OSM", zoom: 13), overview: try file(attribution: "NE", zoom: 5))
        #expect(both.attribution == "OSM; NE")
        let same = LayeredSource(detailed: try file(attribution: "OSM", zoom: 13), overview: try file(attribution: "OSM", zoom: 5))
        #expect(same.attribution == "OSM")
    }
}
