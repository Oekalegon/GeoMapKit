/// How the shape of the land is shaded (IOS-165): slopes turned away from the light darkened, slopes turned to it lightened, flat land
/// left as it is.
///
/// The light comes from a direction on the screen (the top left by default, as on printed maps), so a turned map keeps its light where
/// the eye expects it. The shade is drawn as one image on ``layer``: over the land fills and under water, roads and names.
public struct HillShadeStyle: Sendable, Equatable {
    /// The colour of the slopes turned away from the light; its opacity is that of the steepest such slope.
    public var shadow: MapColor
    /// The colour of the slopes turned to the light; its opacity is that of the slope facing the light straight on.
    public var highlight: MapColor
    /// How strong the shade is at a zoom, 0 (none) to 1: it fades in and out at the ends of ``visibleZoom``.
    public var opacity: ZoomValue<Double>
    /// How many times steeper the slopes are drawn than they are: zoomed out a hill is a few samples wide and would hardly show.
    public var exaggeration: ZoomValue<Double>
    /// Where the light comes from, in degrees clockwise from the top of the screen (315 is the top left).
    public var azimuth: Double
    /// How high the light stands, in degrees above the horizon: lower gives longer, darker shadows.
    public var altitude: Double
    /// The zooms at which the shade is drawn.
    public var visibleZoom: ClosedRange<Double>
    /// The layer it is drawn on: before the steps on this layer and above. On ``MapStyle/standard`` 13, just over the land
    /// fills and under water areas.
    public var layer: Int

    /// Creates a hill shade style.
    public init(
        shadow: MapColor, highlight: MapColor, opacity: ZoomValue<Double>, exaggeration: ZoomValue<Double> = ZoomValue(constant: 1),
        azimuth: Double = 315, altitude: Double = 45, visibleZoom: ClosedRange<Double> = 9...17, layer: Int = 13
    ) {
        self.shadow = shadow
        self.highlight = highlight
        self.opacity = opacity
        self.exaggeration = exaggeration
        self.azimuth = azimuth
        self.altitude = min(max(altitude, 1), 89)
        self.visibleZoom = visibleZoom
        self.layer = layer
    }

    /// The opacity at `zoom`, 0 outside ``visibleZoom``.
    public func opacity(atZoom zoom: Double) -> Double {
        visibleZoom.contains(zoom) ? min(max(opacity.value(atZoom: zoom), 0), 1) : 0
    }
}
