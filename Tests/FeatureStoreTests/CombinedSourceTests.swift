import Foundation
import GeoCore
import Testing

@testable import FeatureStore

/// Several maps as one: which map serves a cell, the bands and credits, and the underlay of a layered source.
@Suite("Combined source")
struct CombinedSourceTests {
    private let first = TileID(zoom: 13, x: 4000, y: 2000)!
    private let second = TileID(zoom: 13, x: 4100, y: 2000)!

    private func file(_ cells: [TileID], attribution: String = "OSM", objectID: Int64 = 1) throws -> FeatureStoreFile {
        var writer = FeatureStoreWriter(
            boundingBox: BoundingBox(south: -85, west: -180, north: 85, east: 180), attribution: attribution, classifierVersion: 18)
        for cell in cells {
            let point = PackedPoint(
                longitude: Int32((cell.northWest.longitude + cell.southEast.longitude) * 0.5e7),
                latitude: Int32((cell.northWest.latitude + cell.southEast.latitude) * 0.5e7))
            try writer.add(
                StoredFeature(
                    classID: FeatureClass.peak.rawValue, kind: .point, objectType: .node, objectID: objectID,
                    parts: [GeometryPart(points: [point])]), band: .detail, cell: cell)
        }
        return try FeatureStoreFile(data: writer.data())
    }

    private func objectID(_ file: FeatureStoreFile?, _ cell: TileID) throws -> Int64? {
        try file?.features(in: cell, band: .detail).first?.objectID
    }

    private func box(_ cell: TileID) -> BoundingBox {
        BoundingBox(south: cell.southEast.latitude, west: cell.northWest.longitude, north: cell.northWest.latitude, east: cell.southEast.longitude)
    }

    @Test("Each cell comes from the map that holds it, and a cell no map holds from none")
    func eachCell() throws {
        let combined = CombinedSource([.init(source: try file([first], objectID: 1)), .init(source: try file([second], objectID: 2))])
        #expect(try objectID(combined.file(containing: first), first) == 1)
        #expect(try objectID(combined.file(containing: second), second) == 2)
        #expect(try combined.file(containing: TileID(zoom: 13, x: 0, y: 0)!) == nil)
    }

    @Test("A map that encloses the cell is preferred to one that only reaches into it")
    func enclosingWins() throws {
        let cell = box(first)
        let half = BoundingBox(south: cell.south, west: cell.west, north: cell.north, east: (cell.west + cell.east) / 2)
        let whole = BoundingBox(south: cell.south - 1, west: cell.west - 1, north: cell.north + 1, east: cell.east + 1)
        let combined = CombinedSource([
            .init(source: try file([first], objectID: 1), bounds: half), .init(source: try file([first], objectID: 2), bounds: whole),
        ])
        #expect(try objectID(combined.file(containing: first), first) == 2)
    }

    @Test("A map whose area is elsewhere is not asked")
    func outsideBounds() throws {
        let combined = CombinedSource([.init(source: try file([first]), bounds: box(second))])
        #expect(try combined.file(containing: first) == nil)
    }

    @Test("The credits are shown once each")
    func credits() throws {
        let combined = CombinedSource([
            .init(source: try file([first])), .init(source: try file([second])), .init(source: try file([], attribution: "Other")),
        ])
        #expect(combined.attribution == "OSM; Other")
    }

    @Test("A layered source has the overview under it above the switch zoom only")
    func underlay() throws {
        let layered = LayeredSource(detailed: try file([first]), overview: try file([second], attribution: "NE"), switchZoom: 7)
        #expect(layered.underlay(atZoom: 7) == nil)
        #expect(layered.underlay(atZoom: 12)?.attribution == "NE")
    }
}
