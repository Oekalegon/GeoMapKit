import FeatureStore
import Foundation
import GeoCore
import MapStyle
import Testing

@testable import MapRender

/// The coarse map under a detailed one: read only where the detail has a gap, and without the names the detail would hide.
@Suite("Underlay")
struct UnderlaySceneTests {
    private let cell = TileID(zoom: 13, x: 4000, y: 2000)!

    private var middle: Coordinate {
        Coordinate(
            latitude: (cell.northWest.latitude + cell.southEast.latitude) / 2,
            longitude: (cell.northWest.longitude + cell.southEast.longitude) / 2)
    }

    private func file(peakNamed name: String, at coordinate: Coordinate, cell: TileID) throws -> FeatureStoreFile {
        var writer = FeatureStoreWriter(
            boundingBox: BoundingBox(south: -85, west: -180, north: 85, east: 180), attribution: name, classifierVersion: 18)
        let point = PackedPoint(longitude: Int32(coordinate.longitude * 1e7), latitude: Int32(coordinate.latitude * 1e7))
        let nameID = writer.intern(name)
        try writer.add(
            StoredFeature(
                classID: FeatureClass.peak.rawValue, kind: .point, objectType: .node, objectID: 1, nameID: nameID,
                parts: [GeometryPart(points: [point])]), band: .detail, cell: cell)
        return try FeatureStoreFile(data: writer.data())
    }

    private func layered() throws -> LayeredSource {
        let beside = TileID(zoom: 13, x: cell.x + 1, y: cell.y)!
        let outside = Coordinate(
            latitude: middle.latitude, longitude: (beside.northWest.longitude + beside.southEast.longitude) / 2)
        // The overview's one cell is the zoom 5 cell round both.
        let coarseCell = TileID(zoom: 5, x: cell.x >> 8, y: cell.y >> 8)!
        var writer = FeatureStoreWriter(
            storageZoom: 5, boundingBox: BoundingBox(south: -85, west: -180, north: 85, east: 180), attribution: "NE", classifierVersion: 18)
        for (id, coordinate) in [(Int64(10), middle), (Int64(11), outside)] {
            let nameID = writer.intern("coarse \(id)")
            try writer.add(
                StoredFeature(
                    classID: FeatureClass.peak.rawValue, kind: .point, objectType: .node, objectID: id, nameID: nameID,
                    parts: [GeometryPart(points: [PackedPoint(longitude: Int32(coordinate.longitude * 1e7), latitude: Int32(coordinate.latitude * 1e7))])]),
                band: .detail, cell: coarseCell)
        }
        return LayeredSource(detailed: try file(peakNamed: "fine", at: middle, cell: cell), overview: try FeatureStoreFile(data: writer.data()))
    }

    @Test("A view wider than the detail reads the overview, and hides its names over the detail")
    func gaps() throws {
        let viewport = MapViewport(center: middle, zoom: 13, width: 600, height: 600)
        let scene = try MapSceneBuilder(source: try layered(), style: .standard).scene(for: viewport)
        #expect(scene.covered.count == 1)
        let names = scene.underlay.flatMap(\.points).reduce(into: [Int64: String?]()) { $0[$1.objectID] = $1.name }
        #expect(names[10] == .some(nil))
        #expect(names[11] == .some("coarse 11"))
        #expect(scene.steps.flatMap(\.points).contains { $0.name == "fine" })
        #expect(scene.attribution == "fine; NE")
    }

    @Test("A source with nothing under it has no underlay")
    func alone() throws {
        let viewport = MapViewport(center: middle, zoom: 15, width: 600, height: 600)
        let scene = try MapSceneBuilder(source: try file(peakNamed: "fine", at: middle, cell: cell), style: .standard).scene(for: viewport)
        #expect(scene.underlay.isEmpty && scene.covered.isEmpty)
    }
}
