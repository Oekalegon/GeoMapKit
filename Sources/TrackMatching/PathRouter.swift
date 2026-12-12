import GeoCore

/// The way along paths and roads between two places, for drawing a route on the map (IOS-161): each new point of a line is
/// joined to the last by the shortest way along a ``LineNetwork``, the matcher's own network and search.
///
/// A place is first moved to the nearest path within ``snapDistance``; a place farther from any is not routed, and the app
/// then draws a straight line. The search goes no farther than ``detourFactor`` times the straight distance between the two
/// places (at least ``minimumSearch``), so that a way round a river, or no way at all, is given up on quickly instead of
/// searching the whole network.
///
/// Cheap to create: the network is shared, and each ``path(from:to:)`` searches anew. Like the matcher, ends of paths that
/// lie within ``hopDistance`` of each other are joined, so a path cut at a cell border is still followed.
public struct PathRouter: Sendable {
    /// A way along the network.
    public struct Path: Sendable, Equatable {
        /// The places along it, in order: the start on the nearest path, the nodes passed, the end on the nearest path.
        public let coordinates: [Coordinate]
        /// Its length along the network, in metres, from the start's place on the network to the end's.
        public let distance: Double

        /// Creates a path.
        public init(coordinates: [Coordinate], distance: Double) {
            self.coordinates = coordinates
            self.distance = distance
        }
    }

    /// The network searched.
    public let network: LineNetwork
    /// How far a place may lie from a path and still be routed, in metres.
    public let snapDistance: Double
    /// The longest way searched, as a multiple of the straight distance.
    public let detourFactor: Double
    /// The shortest limit of a search, in metres: two places close together may still lie on two sides of a block.
    public let minimumSearch: Double
    /// The gap between ends of paths that is bridged, in metres.
    public let hopDistance: Double

    /// Creates a router.
    ///
    /// - Parameters:
    ///   - network: The paths and roads, for example ``LineNetwork/init(source:box:classes:)`` round the area drawn in.
    ///   - snapDistance: How far a place may lie from a path, in metres; a tap on a map is seldom exactly on one.
    ///   - detourFactor: The longest way searched, as a multiple of the straight distance; at least 1.
    ///   - minimumSearch: The shortest limit of a search, in metres.
    ///   - hopDistance: The gap between ends of paths that is bridged, in metres, as the matcher's ``MatchingRules/hopDistance``.
    public init(
        network: LineNetwork, snapDistance: Double = 50, detourFactor: Double = 3, minimumSearch: Double = 1_000,
        hopDistance: Double = 3
    ) {
        self.network = network
        self.snapDistance = max(snapDistance, 0)
        self.detourFactor = max(detourFactor, 1)
        self.minimumSearch = max(minimumSearch, 0)
        self.hopDistance = max(hopDistance, 0)
    }

    /// The nearest place on a path to `coordinate`, within ``snapDistance``; `nil` when there is none.
    public func snapped(_ coordinate: Coordinate) -> EdgeProjection? {
        network.edges(near: coordinate, within: snapDistance).first
    }

    /// The shortest way along the network from `start` to `end`.
    ///
    /// The search visits every node within its limit, so its cost grows with the distance between the two places: a few
    /// hundred metres take a moment, tens of kilometres in a city many thousands of nodes. Call it off the main actor; the
    /// router is `Sendable` and keeps no state between calls.
    ///
    /// - Returns: `nil` when either place lies farther than ``snapDistance`` from a path, or no way is found within the limit of
    ///   the search.
    public func path(from start: Coordinate, to end: Coordinate) -> Path? {
        guard let first = snapped(start), let last = snapped(end) else { return nil }
        let limit = max(minimumSearch, start.distance(to: end) * detourFactor)
        var router = NetworkRouter(network: network, hopDistance: hopDistance)
        let search = router.search(from: first, limit: limit)
        guard let route = router.route(in: search, from: first, to: last) else { return nil }
        var coordinates = [first.coordinate]
        for node in route.nodes { coordinates.append(network.coordinates[node]) }
        coordinates.append(last.coordinate)
        // A start or end that is a node itself would be there twice.
        var unique: [Coordinate] = []
        for coordinate in coordinates where unique.last != coordinate { unique.append(coordinate) }
        return Path(coordinates: unique, distance: route.distance)
    }
}
