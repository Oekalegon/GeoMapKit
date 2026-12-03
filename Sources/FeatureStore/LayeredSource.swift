import Foundation
import GeoCore

/// A detailed map with a coarse map under it, as one source (question 67).
///
/// The overview (a world map made by `geomapkit world-overview`) is read when the view is zoomed out to ``switchZoom`` or less, and
/// the detailed map above it, with the overview under the places the detailed map holds no cell of (``underlay(atZoom:)``). So a map
/// of a country shows the whole world when you zoom out, and at street level the country, with the coarse world around it.
/// The cells, bands and file lookups are those of the detailed map; only ``source(atZoom:)`` chooses, so a detailed map with levels of
/// its own still hands out its level above ``switchZoom``.
public struct LayeredSource: CellSource {
    /// The map that is read above ``switchZoom``.
    public let detailed: any CellSource
    /// The map that is read at ``switchZoom`` and below.
    public let overview: any CellSource
    /// The highest zoom that is read from the overview.
    public let switchZoom: Double

    /// Creates a layered source.
    ///
    /// - Parameters:
    ///   - detailed: The detailed map.
    ///   - overview: The coarse map of a wider area.
    ///   - switchZoom: The highest zoom that is read from the overview. The default is 7, the zoom the world overview is simplified for.
    public init(detailed: any CellSource, overview: any CellSource, switchZoom: Double = 7) {
        self.detailed = detailed
        self.overview = overview
        self.switchZoom = switchZoom
    }

    public var storageZoom: Int { detailed.storageZoom }
    public var bands: [ZoomBand] { detailed.bands }
    /// The credits of both maps, once each.
    public var attribution: String {
        let credits = [detailed.attribution, overview.attribution].filter { !$0.isEmpty }
        return credits.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: "; ")
    }

    public func file(containing cell: TileID) throws -> FeatureStoreFile? {
        try detailed.file(containing: cell)
    }

    public func source(atZoom zoom: Double) -> any CellSource {
        zoom <= switchZoom ? overview.source(atZoom: zoom) : detailed.source(atZoom: zoom)
    }

    /// The overview above ``switchZoom``, where the detailed map is read; below it the overview is the map itself.
    public func underlay(atZoom zoom: Double) -> (any CellSource)? {
        zoom <= switchZoom ? nil : overview.source(atZoom: zoom)
    }
}
