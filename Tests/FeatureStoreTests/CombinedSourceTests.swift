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

    @Test("A map with another cell zoom is left out, also when it comes first")
    func otherCellZoom() throws {
        let odd = FeatureStoreWriter(storageZoom: 5, boundingBox: box(first), attribution: "Odd", classifierVersion: 18)
        let combined = CombinedSource([.init(source: try FeatureStoreFile(data: odd.data())), .init(source: try file([first]))])
        #expect(combined.storageZoom == 13 && combined.parts.count == 1)
        #expect(try combined.file(containing: first) != nil)
        // Alone, it is the map.
        #expect(CombinedSource([.init(source: try FeatureStoreFile(data: odd.data()))]).storageZoom == 5)
    }

    /// A map that can never be read.
    private struct Broken: CellSource {
        var storageZoom: Int { 13 }
        var bands: [ZoomBand] { [.detail] }
        var attribution: String { "" }
        func file(containing cell: TileID) throws -> FeatureStoreFile? { throw FeatureStoreError.corrupt("broken") }
    }

    @Test("A map that can't be read is passed over when another holds the cell, and its error thrown when none does")
    func broken() throws {
        let combined = CombinedSource([.init(source: Broken()), .init(source: try file([first], objectID: 2))])
        #expect(try objectID(combined.file(containing: first), first) == 2)
        #expect(throws: FeatureStoreError.self) { _ = try combined.file(containing: second) }
    }

    /// A set of one block, (140, 75) of zoom 8, with a level 8. Only the manifest is read for the choice of the source.
    private func set() throws -> StoreSet {
        var manifest = StoreManifest(
            formatVersion: 1, classifierVersion: 18, storageZoom: 13, blockZoom: 8, bands: [.overview], profile: "full", attribution: "OSM",
            blocks: [StoreManifest.Block(x: 140, y: 75, file: "blocks/8-140-75.gmk", bytes: 100, builtAt: Date())])
        manifest.levels = [
            StoreManifest.Level(
                topZoom: 8, blockZoom: 8, classes: [3],
                blocks: [StoreManifest.LevelBlock(
                    x: 140, y: 75, file: "levels/8/8-140-75.gmk", bytes: 100, builtAt: Date(),
                    derivedFrom: [StoreManifest.LevelBlock.Origin(x: 140, y: 75, bytes: 100)])])
        ]
        return try StoreSet(manifest: manifest, directory: FileManager.default.temporaryDirectory)
    }

    @Test("A set keeps its coarse levels beside maps inside its blocks, and not beside one that reaches further")
    func levels() throws {
        let set = try set()
        let block = TileID(zoom: 8, x: 140, y: 75)!
        let inside = CombinedSource([.init(source: try file([first]), bounds: box(block)), .init(source: set, bounds: set.boundingBox)])
        #expect(inside.source(atZoom: 8).storageZoom == 10)
        #expect(inside.source(atZoom: 12).storageZoom == 13)
        let beside = TileID(zoom: 8, x: 141, y: 75)!
        let outside = CombinedSource([.init(source: set, bounds: set.boundingBox), .init(source: try file([first]), bounds: box(beside))])
        #expect(outside.source(atZoom: 8).storageZoom == 13)
        let unknown = CombinedSource([.init(source: set, bounds: set.boundingBox), .init(source: try file([first]))])
        #expect(unknown.source(atZoom: 8).storageZoom == 13)
    }
}
