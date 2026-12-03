import FeatureStore
import Foundation
import GeoCore
import Testing

@testable import FeatureStoreBuilder

/// The world overview from tiny hand-made Natural Earth files (question 67).
@Suite("World overview")
struct WorldOverviewBuilderTests {
    /// The world as one ocean polygon with a square of land (10 to 30 degrees east, 10 to 30 north) cut out.
    private static let ocean = """
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"featurecla":"Ocean"},"geometry":{"type":"MultiPolygon","coordinates":[
        [[[-180,-90],[180,-90],[180,90],[-180,90],[-180,-90]],[[10,10],[10,30],[30,30],[30,10],[10,10]]]]}}]}
        """
    private static let coastline = """
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{},"geometry":{"type":"LineString","coordinates":[[10,10],[10,30],[30,30],[30,10],[10,10]]}}]}
        """
    private static let lakes = """
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"name":"Lake Test"},"geometry":{"type":"Polygon","coordinates":[
        [[15,15],[15,20],[20,20],[20,15],[15,15]]]}}]}
        """
    private static let rivers = """
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"name":"River Test"},"geometry":{"type":"MultiLineString","coordinates":[
        [[12,12],[14,16],[16,16]],[[16,16],[20,25]]]}}]}
        """
    private static let borders = """
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"NAME":null},"geometry":{"type":"LineString","coordinates":[[20,10],[20,30]]}}]}
        """
    private static let places = """
        {"type":"FeatureCollection","features":[
        {"type":"Feature","properties":{"name":"Bigtown","pop_max":2500000,"adm0cap":0},"geometry":{"type":"Point","coordinates":[22.5,12.5]}},
        {"type":"Feature","properties":{"name":"Capital","pop_max":5000,"adm0cap":1},"geometry":{"type":"Point","coordinates":[25,15]}},
        {"type":"Feature","properties":{"name":"Hamlet","pop_max":900,"adm0cap":0},"geometry":{"type":"Point","coordinates":[26,16]}}]}
        """

    /// Two countries as polygons with label points; the polygons are not read.
    private static let countries = """
        {"type":"FeatureCollection","features":[
        {"type":"Feature","properties":{"NAME":"Bigland","LABEL_X":20.0,"LABEL_Y":20.0,"LABELRANK":2,"POP_EST":5000000},"geometry":{"type":"Polygon","coordinates":[[[10,10],[10,30],[30,30],[30,10],[10,10]]]}},
        {"type":"Feature","properties":{"NAME":"Smallia","LABEL_X":-50.5,"LABEL_Y":-10.0,"LABELRANK":7},"geometry":null},
        {"type":"Feature","properties":{"NAME":"Nowhere"},"geometry":null},
        {"type":"Feature","properties":{"name":"Unranked","label_x":5.0,"label_y":5.0},"geometry":null}]}
        """

    private func folder(_ files: [String: String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("world-overview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (name, text) in files { try Data(text.utf8).write(to: url.appendingPathComponent("ne_50m_\(name).geojson")) }
        return url
    }

    private func all() throws -> URL {
        try folder([
            "ocean": Self.ocean, "coastline": Self.coastline, "lakes": Self.lakes, "rivers_lake_centerlines": Self.rivers,
            "admin_0_boundary_lines_land": Self.borders, "populated_places_simple": Self.places, "admin_0_countries": Self.countries,
        ])
    }

    private func features(_ file: FeatureStoreFile, class featureClass: FeatureClass) throws -> [StoredFeature] {
        try file.cells().flatMap { try file.features(in: $0, band: .overview, classes: [featureClass.rawValue]) }
    }

    @Test("The file is a normal store: verified, one band, cells of the storage zoom, the credit of Natural Earth")
    func normalStore() throws {
        let result = try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: try all())
        let file = try FeatureStoreFile(data: result.data)
        try file.verify()
        #expect(file.storageZoom == 3)
        #expect(file.bands == [.overview])
        #expect(file.attribution == WorldOverviewBuilder.attribution)
        #expect(file.attribution.contains("Natural Earth"))
        #expect(result.report.bytes == result.data.count)
        #expect(result.report.cells == file.cellCount)
        #expect(result.report.missingFiles.isEmpty)
        #expect(result.report.featuresRead["ne_50m_ocean.geojson"] == 1)
    }

    @Test("Every class of the layers is written, with the object type and kind the style expects")
    func classes() throws {
        let file = try FeatureStoreFile(data: try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: try all()).data)
        for (featureClass, kind) in [
            (FeatureClass.sea, FeatureKind.area), (.coastline, .line), (.waterArea, .area), (.waterEdge, .line), (.waterLine, .line),
            (.countryBorder, .line), (.place, .point),
        ] {
            let found = try features(file, class: featureClass)
            #expect(!found.isEmpty, "\(featureClass)")
            #expect(found.allSatisfy { $0.kind == kind }, "\(featureClass)")
        }
    }

    @Test("The sea covers the cells away from the land and has the land cut out as a hole")
    func seaWithHole() throws {
        let file = try FeatureStoreFile(data: try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: try all()).data)
        // A cell far from the land: one square of sea. The land (10 to 30 degrees) lies in the cells x 4 and y 2, zoom 3 (45 degrees each).
        let far = try file.features(in: TileID(zoom: 3, x: 1, y: 6)!, band: .overview, classes: [FeatureClass.sea.rawValue])
        #expect(far.count == 1)
        #expect(far.first?.parts.count == 1)
        // The cell of the land: the sea has its outer square and the hole of the land, two rings (even-odd).
        let land = try file.features(in: TileID(zoom: 3, x: 4, y: 3)!, band: .overview, classes: [FeatureClass.sea.rawValue])
        #expect(land.first?.parts.count == 2)
    }

    @Test("A feature that crosses cells is one feature with the same ID, and pieces that continue are marked")
    func crossingCells() throws {
        let file = try FeatureStoreFile(data: try WorldOverviewBuilder(storageZoom: 4, topZoom: 7).build(fromFolder: try all()).data)
        let border = try features(file, class: .countryBorder)
        #expect(Set(border.map(\.objectID)).count == 1)
        #expect(border.count >= 2)
        #expect(border.contains { $0.flags.contains(.continuesAfter) })
    }

    @Test("Places carry their name and population, and the rank follows the population or the capital")
    func places() throws {
        let file = try FeatureStoreFile(data: try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: try all()).data)
        let places = try features(file, class: .place)
        #expect(places.count == 3)
        func place(_ name: String) throws -> StoredFeature {
            try #require(places.first { $0.nameID.flatMap { file.string(at: $0) } == name })
        }
        #expect(try place("Bigtown").subclass == 1)
        #expect(try place("Capital").subclass == 2)
        #expect(try place("Hamlet").subclass == 3)
        let tag = try #require(try place("Bigtown").tags.first)
        #expect(file.string(at: tag.key) == "population")
        #expect(file.string(at: tag.value) == "2500000")
    }

    @Test("Latitudes beyond the Web Mercator range are held at its edge, so the polar ocean still builds")
    func polarLatitudes() throws {
        let data = Data(Self.ocean.utf8)
        let features = try NaturalEarthReader.read(data, fileName: "ocean")
        guard case .polygons(let polygons) = features[0].shape else { Issue.record("not a polygon"); return }
        let latitudes = polygons[0][0].map(\.latitude)
        #expect(latitudes.max() == NaturalEarthReader.maximumLatitude)
        #expect(latitudes.min() == -NaturalEarthReader.maximumLatitude)
    }

    @Test("Only the ocean is required: the other layers are listed when they are missing")
    func missingLayers() throws {
        let result = try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: try folder(["ocean": Self.ocean]))
        #expect(result.report.missingFiles.count == 6)
        #expect(throws: WorldOverviewError.missingFile("ne_50m_ocean.geojson")) {
            try WorldOverviewBuilder().build(fromFolder: try folder(["coastline": Self.coastline]))
        }
    }

    @Test("A file that is not GeoJSON is an error that names the file")
    func invalidFile() throws {
        #expect(throws: WorldOverviewError.invalidFile(name: "ne_50m_ocean.geojson", reason: "no list of features")) {
            try WorldOverviewBuilder().build(fromFolder: try folder(["ocean": "not json"]))
        }
        let bad = #"{"features":[{"geometry":{"type":"Point","coordinates":["a","b"]}}]}"#
        #expect(throws: WorldOverviewError.self) { try NaturalEarthReader.read(Data(bad.utf8), fileName: "x") }
    }

    @Test("The same input gives the same bytes")
    func deterministic() throws {
        let input = try all()
        let first = try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: input).data
        let second = try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: input).data
        #expect(first == second)
    }

    @Test("The cell zoom and the simplification zoom are held in range")
    func ranges() {
        #expect(WorldOverviewBuilder(storageZoom: 0).storageZoom == 1)
        #expect(WorldOverviewBuilder(storageZoom: 20).storageZoom == 8)
        #expect(WorldOverviewBuilder(topZoom: 99).topZoom == 12)
    }

    @Test("Features without a usable geometry are skipped and counted; a MultiPoint is read as its first position")
    func skipped() throws {
        let text = """
            {"type":"FeatureCollection","features":[
            {"type":"Feature","properties":{},"geometry":null},
            {"type":"Feature","properties":{},"geometry":{"type":"GeometryCollection","coordinates":[]}},
            {"type":"Feature","properties":{},"geometry":{"type":"MultiPoint","coordinates":[]}},
            {"type":"Feature","properties":{"name":"A"},"geometry":{"type":"MultiPoint","coordinates":[[1,2],[3,4]]}}]}
            """
        var skipped = 0
        let features = try NaturalEarthReader.read(Data(text.utf8), fileName: "x", skipped: &skipped)
        #expect(skipped == 3)
        #expect(features.count == 1)
        guard case .point(let point) = features[0].shape else { Issue.record("not a point"); return }
        #expect(point == PackedPoint(longitude: 10_000_000, latitude: 20_000_000))
    }

    @Test("Lines on the antimeridian build and stay at 180 degrees")
    func antimeridian() throws {
        let line = #"{"features":[{"geometry":{"type":"LineString","coordinates":[[180,-20],[180,0],[180,20]]}}]}"#
        let input = try folder(["ocean": Self.ocean, "coastline": line])
        let result = try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: input)
        let file = try FeatureStoreFile(data: result.data)
        try file.verify()
        let longitudes = try features(file, class: .coastline).flatMap { $0.parts.flatMap(\.points) }.map(\.longitude)
        #expect(!longitudes.isEmpty)
        #expect(longitudes.allSatisfy { $0 == 1_800_000_000 })
    }

    @Test("A higher top zoom keeps more vertices of a dense line")
    func simplification() throws {
        let points = (0...200).map { "[\(Double($0) * 0.1), \(sin(Double($0) / 5) * 0.05)]" }.joined(separator: ",")
        let line = #"{"features":[{"geometry":{"type":"LineString","coordinates":[\#(points)]}}]}"#
        let input = try folder(["ocean": Self.ocean, "coastline": line])
        let coarse = try WorldOverviewBuilder(storageZoom: 3, topZoom: 3).build(fromFolder: input).report.vertices
        let fine = try WorldOverviewBuilder(storageZoom: 3, topZoom: 10).build(fromFolder: input).report.vertices
        #expect(coarse < fine)
    }

    @Test("A lake too small to fill has no outline either")
    func tinyLake() throws {
        let tiny = #"{"features":[{"geometry":{"type":"Polygon","coordinates":[[[15,15],[15,15.0001],[15.0001,15.0001],[15,15]]]}}]}"#
        let input = try folder(["ocean": Self.ocean, "lakes": tiny])
        let file = try FeatureStoreFile(data: try WorldOverviewBuilder().build(fromFolder: input).data)
        #expect(try features(file, class: .waterArea).isEmpty)
        #expect(try features(file, class: .waterEdge).isEmpty)
    }

    @Test("Countries are names at their label points, ranked by the label rank; one without a label point is skipped")
    func countryNames() throws {
        let result = try WorldOverviewBuilder(storageZoom: 3).build(fromFolder: try all())
        let file = try FeatureStoreFile(data: result.data)
        try file.verify()
        let names = try features(file, class: .countryName)
        #expect(names.count == 3)
        let big = try #require(names.first { $0.subclass == 2 })
        #expect(big.kind == .point)
        #expect(big.parts[0].points == [PackedPoint(longitude: 200_000_000, latitude: 200_000_000)])
        #expect(file.string(at: try #require(big.nameID)) == "Bigland")
        #expect(names.contains { $0.subclass == 7 })
        let population = try #require(big.tags.first)
        #expect(file.string(at: population.key) == "population" && file.string(at: population.value) == "5000000")
        // Lower-case property names are read too, and a country without a label rank gets rank 10 and no population tag.
        let unranked = try #require(names.first { $0.nameID.flatMap { file.string(at: $0) } == "Unranked" })
        #expect(unranked.subclass == 10 && unranked.tags.isEmpty)
        // The IDs follow the importance, whatever the order in the file: the label placer breaks ties by ID.
        #expect(names.sorted { $0.objectID < $1.objectID }.map(\.subclass) == [2, 7, 10])
        #expect(result.report.featuresSkipped == 1)
    }
}
