/// How contour lines are drawn (IOS-165): a line at every height that is a multiple of the interval, every ``indexEvery``th line (the
/// index line) wider and with its height written along it.
///
/// The lines are drawn on ``layer``, after the hill shade when both are on the same layer.
public struct ContourStyle: Sendable, Equatable {
    /// The colour of the lines.
    public var color: MapColor
    /// The width of a line, in points.
    public var width: ZoomValue<Double>
    /// The width of an index line, in points.
    public var indexWidth: ZoomValue<Double>
    /// The height between two lines, by zoom: each applies from its zoom until the next.
    public var intervals: [ContourInterval]
    /// Every how many lines is an index line (counting from 0 m).
    public var indexEvery: Int
    /// The style of the heights written along index lines; its `visibleZoom` says from when. `nil` writes none.
    public var label: LabelStyle?
    /// The zooms at which lines are drawn.
    public var visibleZoom: ClosedRange<Double>
    /// The layer they are drawn on: before the steps on this layer and above.
    public var layer: Int

    /// Creates a contour style.
    public init(
        color: MapColor, width: ZoomValue<Double>, indexWidth: ZoomValue<Double>, intervals: [ContourInterval], indexEvery: Int = 5,
        label: LabelStyle? = nil, visibleZoom: ClosedRange<Double> = 11...24, layer: Int = 13
    ) {
        self.color = color
        self.width = width
        self.indexWidth = indexWidth
        self.intervals = intervals.filter { $0.metres > 0 && $0.metres.isFinite }.sorted { $0.fromZoom < $1.fromZoom }
        self.indexEvery = max(indexEvery, 1)
        self.label = label
        self.visibleZoom = visibleZoom
        self.layer = layer
    }

    /// The height between two lines at `zoom`, in metres: `nil` outside ``visibleZoom`` or below the first interval.
    public func interval(atZoom zoom: Double) -> Double? {
        guard visibleZoom.contains(zoom) else { return nil }
        return intervals.last { $0.fromZoom <= zoom }?.metres
    }

    /// Whether the line at `height` is an index line at an interval.
    public func isIndex(_ height: Double, interval: Double) -> Bool {
        let step = (height / interval).rounded()
        return Int(step) % indexEvery == 0
    }
}

/// The height between two contour lines from a zoom on.
public struct ContourInterval: Sendable, Equatable, Codable {
    /// The zoom from which it applies.
    public var fromZoom: Double
    /// The height between two lines, in metres.
    public var metres: Double

    /// Creates an interval.
    public init(fromZoom: Double, metres: Double) {
        self.fromZoom = fromZoom
        self.metres = metres
    }
}
