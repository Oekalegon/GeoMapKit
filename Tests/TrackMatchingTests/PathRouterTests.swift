import FeatureStore
import Foundation
import GeoCore
import Testing

@testable import TrackMatching

/// The way along paths between two places, for drawing (IOS-161).
@Suite("Path router")
struct PathRouterTests {
    /// 60 N, 10 E; one step is 0.0001 degrees (5.57 m east, 11.1 m north).
    private func packed(_ east: Double, _ north: Double) -> PackedPoint {
        PackedPoint(longitude: 100_000_000 + Int32((east * 1_000).rounded()), latitude: 600_000_000 + Int32((north * 1_000).rounded()))
    }

    private func place(_ east: Double, _ north: Double) -> Coordinate {
        Coordinate(latitude: 60 + north * 0.0001, longitude: 10 + east * 0.0001)
    }

    private func way(_ id: Int64, _ points: [(Double, Double)]) -> StoredFeature {
        StoredFeature(
            classID: FeatureClass.path.rawValue, kind: .line, objectType: .way, objectID: id,
            parts: [GeometryPart(points: points.map { packed($0.0, $0.1) })])
    }

    /// An L: a way east for 50 steps, then north for 40 steps from its end.
    private func corner() -> LineNetwork { LineNetwork(features: [way(1, [(0, 0), (50, 0)]), way(2, [(50, 0), (50, 40)])]) }

    @Test("Round a corner the path goes by it, from the places on the paths nearest to the two given")
    func roundCorner() throws {
        let router = PathRouter(network: corner())
        // A little off the paths, as a tap is.
        let path = try #require(router.path(from: place(10, 1), to: place(51, 20)))
        #expect(path.coordinates.count == 3)
        #expect(path.coordinates[1] == place(50, 0))
        #expect(abs(path.coordinates[0].latitude - 60) < 1e-6)
        #expect(abs(path.distance - (40 * 5.57 + 20 * 11.1)) < 2)
    }

    @Test("On one path the way is the stretch between the two places")
    func oneEdge() throws {
        let path = try #require(PathRouter(network: corner()).path(from: place(10, 0), to: place(30, 0)))
        #expect(path.coordinates.count == 2)
        #expect(abs(path.distance - 20 * 5.57) < 1)
    }

    @Test("A place far from any path isn't routed")
    func farAway() {
        let router = PathRouter(network: corner(), snapDistance: 20)
        #expect(router.snapped(place(10, 10)) == nil)
        #expect(router.path(from: place(10, 10), to: place(50, 20)) == nil)
        #expect(router.path(from: place(10, 0), to: place(50, 20)) != nil)
    }

    @Test("A way much longer than the straight line is given up on")
    func detour() throws {
        // Two paths side by side, 20 steps (222 m) apart, joined only 200 steps (1.1 km) away.
        let network = LineNetwork(features: [
            way(1, [(0, 0), (200, 0)]), way(2, [(0, 20), (200, 20)]), way(3, [(200, 0), (200, 20)]),
        ])
        let near = PathRouter(network: network, detourFactor: 3, minimumSearch: 0)
        #expect(near.path(from: place(0, 0), to: place(0, 20)) == nil)
        let far = PathRouter(network: network, detourFactor: 20, minimumSearch: 0)
        let path = try #require(far.path(from: place(0, 0), to: place(0, 20)))
        #expect(path.coordinates.count == 4)
    }
}
