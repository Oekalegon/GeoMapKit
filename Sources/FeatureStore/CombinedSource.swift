import Foundation
import GeoCore

/// Several maps shown as one: each cell is read from a map that holds it, so a user who has maps of more than one area never has to
/// choose between them.
///
/// Where two maps hold the same cell, a map whose area encloses the whole cell is preferred to one that only reaches into it (the
/// edge of a map cut to an area), and otherwise the earlier one in the list wins. Lines that run from one map into another are joined
/// like lines that run from one block file into the next.
///
/// All maps must have the same cell zoom; a map with another one is left out (see ``parts``). With more than one map, the cells of
/// the maps themselves are read at every zoom: the coarse levels of a set of blocks have cell zooms of their own and are only used
/// when the set is the only map.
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

    /// - Parameter parts: The maps, in order of preference. Those whose cell zoom differs from the first one's are left out.
    public init(_ parts: [Part]) {
        let zoom = parts.first?.source.storageZoom
        self.parts = parts.filter { $0.source.storageZoom == zoom }
    }

    public var storageZoom: Int { parts.first?.source.storageZoom ?? 13 }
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

    public func source(atZoom zoom: Double) -> any CellSource {
        parts.count == 1 ? parts[0].source.source(atZoom: zoom) : self
    }
}
