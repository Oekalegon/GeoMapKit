import Foundation
import GeoCore

/// Several maps shown as one: each cell is read from a map that holds it, so a user who has maps of more than one area never has to
/// choose between them.
///
/// Where two maps hold the same cell, a map whose area encloses the whole cell is preferred to one that only reaches into it (the
/// edge of a map cut to an area), and otherwise the earlier one in the list wins. Lines that run from one map into another are joined
/// like lines that run from one block file into the next.
///
/// All maps must have the same cell zoom (``cellZoom(of:)``); a map with another one is left out (see ``parts``). The coarse levels of
/// a set of blocks have cell zooms of their own, so they can't be mixed with the cells of other maps: a level is used when the set
/// holds the blocks of every other map's area (``source(atZoom:)``), and otherwise the cells of the maps themselves are read.
public struct CombinedSource: CellSource {
    /// One map: where its cells come from, and the area it covers when it says.
    public struct Part: Sendable {
        public let source: any CellSource
        public let bounds: BoundingBox?

        public init(source: any CellSource, bounds: BoundingBox? = nil) {
            self.source = source
            self.bounds = bounds
        }
    }

    /// The maps that are read, in order of preference.
    public let parts: [Part]

    /// The cell zoom of the maps the kit's builders make.
    public static let usualCellZoom = 13

    /// - Parameter parts: The maps, in order of preference. Those whose cell zoom is not ``cellZoom(of:)`` are left out.
    public init(_ parts: [Part]) {
        let zoom = Self.cellZoom(of: parts.map(\.source))
        self.parts = parts.filter { $0.source.storageZoom == zoom }
    }

    /// The cell zoom that maps are combined at: ``usualCellZoom`` when one of them has it, so that an odd file doesn't take the
    /// usual maps off the screen, and otherwise the first one's.
    ///
    /// - Parameter sources: The maps, in order of preference.
    public static func cellZoom(of sources: [any CellSource]) -> Int {
        if sources.contains(where: { $0.storageZoom == usualCellZoom }) { return usualCellZoom }
        return sources.first?.storageZoom ?? usualCellZoom
    }

    public var storageZoom: Int { parts.first?.source.storageZoom ?? Self.usualCellZoom }
    /// The bands that any of the maps holds.
    public var bands: [ZoomBand] { Set(parts.flatMap(\.source.bands)).sorted() }
    /// The credits of the maps, once each.
    public var attribution: String {
        parts.map(\.source.attribution).reduce(into: [String]()) { if !$1.isEmpty && !$0.contains($1) { $0.append($1) } }
            .joined(separator: "; ")
    }

    /// The file of the preferred map that holds the cell. A map that can't be read there counts as not holding it, so one damaged
    /// block doesn't take the other maps off the screen.
    ///
    /// - Throws: The first error, when no other map holds the cell.
    public func file(containing cell: TileID) throws -> FeatureStoreFile? {
        let northWest = cell.northWest, southEast = cell.southEast
        var partly: FeatureStoreFile?
        var failure: (any Error)?
        for part in parts {
            if let bounds = part.bounds,
                bounds.east < northWest.longitude || bounds.west > southEast.longitude
                    || bounds.north < southEast.latitude || bounds.south > northWest.latitude
            {
                continue
            }
            do {
                guard let file = try part.source.file(containing: cell) else { continue }
                let encloses = part.bounds.map { $0.contains(northWest) && $0.contains(southEast) } ?? false
                if encloses { return file }
                if partly == nil { partly = file }
            } catch {
                if failure == nil { failure = error }
            }
        }
        if partly == nil, let failure { throw failure }
        return partly
    }

    /// One map hands out its own source. With more, a set of blocks that has a level for the zoom, and holds the blocks of every other
    /// map's area, hands out that level: without it a view of a few hundred kilometres reads many thousands of cells. The level shows
    /// the set's data there, also where another map is preferred. Otherwise this source itself.
    ///
    /// - Parameter zoom: The fractional zoom of the view (256-point tiles).
    public func source(atZoom zoom: Double) -> any CellSource {
        if parts.count == 1 { return parts[0].source.source(atZoom: zoom) }
        for (index, part) in parts.enumerated() {
            guard let set = part.source as? StoreSet, let level = set.level(forZoom: zoom) else { continue }
            let holdsTheRest = parts.indices.allSatisfy { other in
                other == index || parts[other].bounds.map { set.hasBlocks(covering: $0) } == true
            }
            if holdsTheRest { return level }
        }
        return self
    }
}
