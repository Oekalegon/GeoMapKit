import FeatureStore
import Foundation
import Testing

@testable import MapLibrary

@MainActor
@Suite("All maps as one")
struct OpenedMapsTests {
    @Test("a library without maps has no source")
    func empty() throws {
        let (library, _) = try MapTestSupport.library()
        let all = library.openAll()
        #expect(all.source == nil && all.maps.isEmpty && all.failures.isEmpty)
    }

    @Test("every map is part of the source, and one that can't be opened is listed and left out")
    func openAll() throws {
        let (library, _) = try MapTestSupport.library()
        let source = try MapTestSupport.folder()
        library.add([try MapTestSupport.storeFile(named: "a.gmk", in: source), try MapTestSupport.storeFile(named: "b.gmk", in: source)])
        #expect(library.openAll().source?.parts.count == 2)
        try Data("damaged".utf8).write(to: library.mapsDirectory.appendingPathComponent("a.gmk"))
        library.reload()
        let all = library.openAll()
        #expect(all.source?.parts.count == 1)
        #expect(all.failures.map(\.id) == ["a.gmk"])
    }

    @Test("the key changes when a map is added or removed")
    func key() throws {
        let (library, _) = try MapTestSupport.library()
        let empty = library.allMapsKey
        library.add([try MapTestSupport.storeFile(in: try MapTestSupport.folder())])
        #expect(library.allMapsKey != empty)
        #expect(library.openAll().key == library.allMapsKey)
        try library.delete(library.maps[0])
        #expect(library.allMapsKey == empty)
    }

    @Test("a map whose cell zoom doesn't fit the others is listed and left out")
    func otherCellZoom() throws {
        let (library, _) = try MapTestSupport.library()
        let source = try MapTestSupport.folder()
        let odd = source.appendingPathComponent("world.gmk")
        try FeatureStoreWriter(storageZoom: 5, boundingBox: MapTestSupport.area, attribution: "NE").write(to: odd)
        library.add([try MapTestSupport.storeFile(named: "a.gmk", in: source), odd])
        let all = library.openAll()
        #expect(all.maps.map(\.id) == ["a.gmk"])
        #expect(all.failures.map(\.id) == ["world.gmk"])
        #expect(all.source?.storageZoom == 13)
    }
}
