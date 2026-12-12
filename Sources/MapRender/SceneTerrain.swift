/// The shape of the land in a scene (IOS-165): the hill shade and the contour lines, worked out from heights for the scene's view by
/// ``TerrainBuilder``, in screen points like the rest of the scene.
public struct SceneTerrain: Sendable, Equatable {
    /// The shade, or `nil` when the style or the zoom has none.
    public var shade: SceneShade?
    /// The contour lines, empty when the style or the zoom has none.
    public var contours: [SceneContour]

    /// Creates the terrain of a scene.
    public init(shade: SceneShade?, contours: [SceneContour]) {
        self.shade = shade
        self.contours = contours
    }
}

/// The hill shade of a scene: a small image, one pixel for every ``spacing`` points, drawn stretched over the view.
public struct SceneShade: Sendable, Equatable {
    /// The screen point of the centre of the first pixel.
    public var origin: ScreenPoint
    /// Points between two pixels.
    public var spacing: Double
    public var columns: Int
    public var rows: Int
    /// Red, green, blue and opacity per pixel, the colour multiplied by the opacity, row after row from the top.
    public var pixels: [UInt8]

    /// Creates a shade.
    public init(origin: ScreenPoint, spacing: Double, columns: Int, rows: Int, pixels: [UInt8]) {
        self.origin = origin
        self.spacing = spacing
        self.columns = columns
        self.rows = rows
        self.pixels = pixels
    }

    /// The opacity of the pixel nearest to a screen point, 0 to 1; 0 outside.
    public func opacity(at point: ScreenPoint) -> Double {
        let column = Int(((point.x - origin.x) / spacing).rounded()), row = Int(((point.y - origin.y) / spacing).rounded())
        guard (0..<columns).contains(column), (0..<rows).contains(row) else { return 0 }
        return Double(pixels[(row * columns + column) * 4 + 3]) / 255
    }
}

/// A contour line of a scene.
public struct SceneContour: Sendable, Equatable {
    /// The line, in screen points; closed when the last point is the first.
    public var points: [ScreenPoint]
    /// Its height, in metres.
    public var height: Double
    /// Whether it is an index line, drawn wider and with its height along it.
    public var isIndex: Bool

    /// Creates a contour line.
    public init(points: [ScreenPoint], height: Double, isIndex: Bool) {
        self.points = points
        self.height = height
        self.isIndex = isIndex
    }
}
