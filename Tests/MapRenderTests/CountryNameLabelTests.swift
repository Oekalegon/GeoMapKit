import FeatureStore
import GeoCore
import MapStyle
import Testing

@testable import MapRender

/// The names of countries on the world overview (question 67).
@Suite("Country names")
struct CountryNameLabelTests {
    private let viewport = MapViewport(center: Coordinate(latitude: 40, longitude: -100), zoom: 2, width: 800, height: 600)

    private func country(_ id: Int64, _ name: String, x: Double, population: Int) -> ScenePoint {
        ScenePoint(featureClass: .countryName, objectID: id, position: ScreenPoint(x: x, y: 300), name: name, subclass: 2, population: population)
    }

    private func candidates(_ points: [ScenePoint]) -> [LabelCandidate] {
        let scene = MapScene(
            viewport: viewport, band: .overview, steps: [SceneStep(step: DrawStep(featureClass: .countryName, part: .body), points: points)],
            cellCount: 1)
        return LabelCandidates.collect(from: scene, style: .standard)
    }

    @Test func ofTwoNeighboursOfOneRankTheOneWithMorePeopleIsNamed() {
        let points = [country(1, "Small", x: 300, population: 1_000_000), country(2, "Big", x: 330, population: 90_000_000)]
        #expect(candidates(points).map(\.text) == ["Big"])
    }

    @Test func aCountryNameGoesBeforeACityNameThatOverlapsIt() throws {
        let countryStyle = try #require(MapStyle.standard.classes[.countryName]?.label)
        let cityStyle = try #require(MapStyle.standard.classes[.place]?.label)
        #expect(countryStyle.priority > cityStyle.priority)
    }

    @Test func theSceneCarriesThePopulationOfACountry() throws {
        var writer = FeatureStoreWriter(storageZoom: 3, boundingBox: BoundingBox(south: -80, west: -170, north: 80, east: 170), attribution: "")
        let cell = try #require(TileID(zoom: 3, x: 1, y: 3))
        let tag = StoredTag(key: writer.intern("population"), value: writer.intern("330000000"))
        try writer.add(
            StoredFeature(
                classID: FeatureClass.countryName.rawValue, subclass: 2, kind: .point, objectType: .node, objectID: 1,
                nameID: writer.intern("Land"), tags: [tag], parts: [GeometryPart(points: [PackedPoint(longitude: -1_000_000_000, latitude: 300_000_000)])]),
            band: .overview, cell: cell)
        let file = try FeatureStoreFile(data: try writer.data())
        let view = MapViewport(center: Coordinate(latitude: 30, longitude: -100), zoom: 3, width: 400, height: 400)
        let scene = try MapSceneBuilder(source: file, style: .standard).scene(for: view)
        let point = try #require(scene.steps.flatMap(\.points).first { $0.featureClass == .countryName })
        #expect(point.population == 330_000_000)
    }
}
