import CoreGraphics
import FeatureStore
import Foundation
import GeoCore
import ImageIO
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

    @Test("A name of the coarse map gets only the room the detail's names leave, also with a lower ID, and the same ID")
    func nameOrder() throws {
        let style = try #require(MapStyle.standard.style(for: .peak)?.label)
        func candidate(_ text: String, id: Int64, x: Double) -> LabelCandidate {
            LabelCandidate(objectID: id, text: text, anchor: ScreenPoint(x: x, y: 50), symbolRadius: 0, fontSize: 10, style: style)
        }
        let measure: (String, Double) -> (width: Double, height: Double) = { text, _ in (Double(text.count) * 6, 10) }
        let detail = candidate("detail", id: 900, x: 100)
        // Room for one name only where both anchors are.
        let crowded = LabelPlacer.place([detail], under: [candidate("coarse", id: 1, x: 100)], viewWidth: 140, viewHeight: 60, measure: measure)
        #expect(crowded.first?.text == "detail")
        let apart = LabelPlacer.place([detail], under: [candidate("coarse", id: 900, x: 300)], viewWidth: 400, viewHeight: 100, measure: measure)
        #expect(apart.map(\.text) == ["detail", "coarse"])
    }

    @Test("The coarse map is drawn where there is no detail, and painted out where there is")
    func drawing() throws {
        let viewport = MapViewport(center: middle, zoom: 16, width: 64, height: 64)
        func square(_ west: Double, _ east: Double) -> [ScreenPoint] {
            [(west, 0.0), (east, 0), (east, 64), (west, 64), (west, 0)].map { ScreenPoint(x: $0.0, y: $0.1) }
        }
        let water = SceneArea(featureClass: .waterArea, objectID: 1, rings: [square(0, 64)], outline: [])
        var scene = MapScene(viewport: viewport, band: .detail, steps: [], cellCount: 1)
        scene.underlay = [SceneStep(step: DrawStep(featureClass: .waterArea, part: .body), areas: [water])]
        // The detail holds the left half and has nothing in it.
        scene.covered = [square(0, 32)]
        let png = try CoreGraphicsRenderer().pngData(for: scene, style: .standard, scale: 1)
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var buffer = [UInt8](repeating: 0, count: 64 * 64 * 4)
        let context = try #require(CGContext(
            data: &buffer, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64 * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        func isColor(x: Int, _ color: MapColor) -> Bool {
            let found = buffer[((32 * 64 + x) * 4)...].prefix(3)
            return zip(found, [color.red, color.green, color.blue]).allSatisfy { abs(Int($0) - Int(($1 * 255).rounded())) <= 2 }
        }
        let fill = try #require(MapStyle.standard.style(for: .waterArea)?.fill?.color.value(atZoom: 16))
        #expect(isColor(x: 16, MapStyle.standard.background))
        #expect(isColor(x: 48, fill))
    }
}
