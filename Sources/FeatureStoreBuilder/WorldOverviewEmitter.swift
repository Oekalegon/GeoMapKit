import FeatureStore
import Foundation
import GeoCore

/// Turns the features of the Natural Earth layers into pieces in the cells of the overview file.
struct WorldOverviewEmitter {
    var writer: FeatureStoreWriter
    let storageZoom: Int
    /// The Douglas–Peucker tolerance in projected radians.
    let tolerance: Double
    var pieces = 0
    var vertices = 0
    var piecesByClass: [String: Int] = [:]

    init(writer: FeatureStoreWriter, tolerance: Double) {
        self.writer = writer
        storageZoom = writer.storageZoom
        self.tolerance = tolerance
    }

    /// The class, kind and object type a layer is stored as, and the offset of its feature IDs (a layer's IDs do not meet another's).
    private func plan(_ layer: NaturalEarthLayer) -> (FeatureClass, FeatureKind, StoredObjectType, Int64) {
        switch layer {
        case .ocean: return (.sea, .area, .way, 1_000_000)
        case .coastline: return (.coastline, .line, .way, 2_000_000)
        case .lakes: return (.waterArea, .area, .way, 3_000_000)
        case .rivers: return (.waterLine, .line, .way, 4_000_000)
        case .borders: return (.countryBorder, .line, .way, 5_000_000)
        case .places: return (.place, .point, .node, 6_000_000)
        case .countries: return (.countryName, .point, .node, 7_000_000)
        }
    }

    mutating func emit(_ features: [NaturalEarthFeature], layer: NaturalEarthLayer) throws {
        let (featureClass, kind, objectType, firstID) = plan(layer)
        // Countries are numbered in the order of their importance: where two of their names overlap, the label placer gives the place to
        // the lower ID.
        let ordered =
            layer == .countries
            ? features.sorted {
                (Self.subclass($0, class: featureClass), -($0.population ?? 0), $0.name ?? "")
                    < (Self.subclass($1, class: featureClass), -($1.population ?? 0), $1.name ?? "")
            }
            : features
        for (index, feature) in ordered.enumerated() {
            let id = firstID + Int64(index)
            let nameID = feature.name.map { writer.intern($0) }
            switch feature.shape {
            case .point(let point):
                guard kind == .point, let cell = CellRect.tile(owning: point, zoom: storageZoom) else { continue }
                var tags: [StoredTag] = []
                if let population = feature.population { tags = [StoredTag(key: writer.intern("population"), value: writer.intern(String(population)))] }
                try add(
                    StoredFeature(
                        classID: featureClass.rawValue, subclass: Self.subclass(feature, class: featureClass), kind: .point, objectType: objectType, objectID: id,
                        nameID: nameID, tags: tags, parts: [GeometryPart(points: [point])]),
                    cell: cell, class: featureClass)
            case .lines(let lines) where kind == .line:
                try emitLines(lines, class: featureClass, objectType: objectType, id: id, nameID: nameID)
            case .polygons(let polygons) where kind == .area:
                for (number, polygon) in polygons.enumerated() {
                    // The part number is added to the ID, so a feature has up to 100 parts before IDs meet those of the next.
                    let kept = try emitPolygon(polygon, class: featureClass, objectType: objectType, id: id * 100 + Int64(number), nameID: nameID)
                    // The outline of a lake is a line of its own, as in the blocks (`waterEdge`). A ring too small to fill has none either.
                    if layer == .lakes {
                        try emitLines(kept, class: .waterEdge, objectType: objectType, id: id * 100 + Int64(number), nameID: nameID)
                    }
                }
            default: continue
            }
        }
    }

    /// The subclass of a point: the label rank of a country (1 to 255, 1 the largest; 10 where Natural Earth gives none), or the rank of a place.
    static func subclass(_ feature: NaturalEarthFeature, class featureClass: FeatureClass) -> UInt8 {
        featureClass == .countryName ? UInt8(min(max(feature.labelRank ?? 10, 1), 255)) : placeRank(feature)
    }

    /// The rank of a place, the subclass the style thins by: a city of a million people or a capital, a town of a hundred thousand, a village.
    static func placeRank(_ feature: NaturalEarthFeature) -> UInt8 {
        let population = feature.population ?? 0
        if population >= 1_000_000 { return 1 }
        if population >= 100_000 || feature.isCapital { return 2 }
        return 3
    }

    private mutating func emitLines(
        _ lines: [[PackedPoint]], class featureClass: FeatureClass, objectType: StoredObjectType, id: Int64, nameID: UInt32?
    ) throws {
        for line in lines where line.count >= 2 {
            let simplified = GeometrySimplifier.simplify(line: line, tolerance: tolerance)
            guard simplified.count >= 2 else { continue }
            for (cell, piece) in CellSplitter.split(line: simplified, zoom: storageZoom) {
                try add(
                    StoredFeature(
                        classID: featureClass.rawValue, kind: .line, objectType: objectType, objectID: id, flags: piece.flags,
                        offsetAlongLine: piece.offsetCentimetres, nameID: nameID, parts: [GeometryPart(points: piece.points)]),
                    cell: cell, class: featureClass)
            }
        }
    }

    /// Writes the fill of a polygon and returns the rings that were big enough to keep, each closed.
    @discardableResult
    private mutating func emitPolygon(
        _ rings: [[PackedPoint]], class featureClass: FeatureClass, objectType: StoredObjectType, id: Int64, nameID: UInt32?
    ) throws -> [[PackedPoint]] {
        var partsByCell: [TileID: [GeometryPart]] = [:]
        var kept: [[PackedPoint]] = []
        for ring in rings {
            guard let simplified = GeometrySimplifier.simplify(ring: ring, tolerance: tolerance) else { continue }
            kept.append(simplified + [simplified[0]])
            for (cell, piece) in CellSplitter.split(ring: simplified, zoom: storageZoom) { partsByCell[cell, default: []].append(piece.part) }
        }
        for cell in partsByCell.keys.sorted(by: { ($0.y, $0.x) < ($1.y, $1.x) }) {
            guard let parts = FeatureEmitter.withoutCancellingSquares(partsByCell[cell] ?? [], in: cell), !parts.isEmpty else { continue }
            try add(
                StoredFeature(
                    classID: featureClass.rawValue, kind: .area, objectType: objectType, objectID: id, nameID: nameID, parts: parts),
                cell: cell, class: featureClass)
        }
        return kept
    }

    private mutating func add(_ feature: StoredFeature, cell: TileID, class featureClass: FeatureClass) throws {
        try writer.add(feature, band: .overview, cell: cell)
        pieces += 1
        vertices += feature.parts.reduce(0) { $0 + $1.points.count }
        piecesByClass["\(featureClass)", default: 0] += 1
    }
}
