import Elevation
import SwiftUI

/// The heights the maps below a view shade the land and draw contour lines with (IOS-165), and whether to do either: set with
/// `View.mapTerrain(_:)`.
///
/// The style decides how and at which zooms (``MapStyle/MapStyle/hillShade``, ``MapStyle/MapStyle/contours``); these switches only turn
/// each off, as an app's setting does. Both are drawn into the map's cached image, so they cost nothing while the map is moved; a map
/// draws a new image when the value changes, keeping the old one on screen until it is ready.
///
/// Two values are the same when their ``revision`` and switches are: the heights themselves aren't compared, so give a new revision
/// when they change (new grids arrived), or the maps keep what they drew.
public struct MapTerrain: Sendable, Equatable {
    /// Where the heights come from.
    public var heights: any HeightSource
    /// Whether to shade the land.
    public var hillShade: Bool
    /// Whether to draw contour lines.
    public var contours: Bool
    /// Changes when the heights do.
    public var revision: Int

    /// Creates the terrain for the maps.
    public init(heights: any HeightSource, hillShade: Bool = true, contours: Bool = true, revision: Int = 0) {
        self.heights = heights
        self.hillShade = hillShade
        self.contours = contours
        self.revision = revision
    }

    /// Whether either is drawn.
    public var isOn: Bool { hillShade || contours }

    public static func == (lhs: MapTerrain, rhs: MapTerrain) -> Bool {
        lhs.revision == rhs.revision && lhs.hillShade == rhs.hillShade && lhs.contours == rhs.contours
    }
}

private struct MapTerrainKey: EnvironmentKey {
    static let defaultValue: MapTerrain? = nil
}

extension EnvironmentValues {
    /// The heights the maps below this view shade the land and draw contour lines with; `nil` for neither.
    public var mapTerrain: MapTerrain? {
        get { self[MapTerrainKey.self] }
        set { self[MapTerrainKey.self] = newValue }
    }
}

extension View {
    /// Shades the land and draws contour lines on the maps below this view, from `terrain`'s heights, as their style says; `nil`
    /// draws neither. See ``MapTerrain``.
    public func mapTerrain(_ terrain: MapTerrain?) -> some View {
        environment(\.mapTerrain, terrain)
    }
}
