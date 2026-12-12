import Elevation
import MapStyle

/// Works out the hill shade and contour lines of a view from heights (IOS-165), for ``MapScene/terrain``.
///
/// It reads the heights once for the view, at one sample every ``spacing`` points, from grids reduced to about that fineness when
/// zoomed out (see ``HeightSource/grids(covering:reduction:)``), so the work and the memory follow the size of the view, not of the
/// area. It runs where the scene is built, off the main thread.
public enum TerrainBuilder {
    /// Points between two samples: the lines are traced through them, and the shade has one pixel per sample when zoomed out.
    public static let spacing = 2.0

    /// The terrain of a view, or `nil` when the style has none at its zoom, none is wanted, or there are no heights there.
    ///
    /// - Parameters:
    ///   - viewport: The view.
    ///   - heights: Where the heights come from.
    ///   - style: The style, with its ``MapStyle/hillShade`` and ``MapStyle/contours``.
    ///   - hillShade: Whether to shade (an app's setting); the style decides too.
    ///   - contours: Whether to draw contour lines (an app's setting); the style decides too.
    public static func terrain(
        for viewport: MapViewport, heights: any HeightSource, style: MapStyle, hillShade: Bool = true, contours: Bool = true
    ) -> SceneTerrain? {
        let zoom = viewport.zoom
        let shadeStyle = hillShade ? style.hillShade : nil
        let opacity = shadeStyle?.opacity(atZoom: zoom) ?? 0
        let contourStyle = contours ? style.contours : nil
        let interval = contourStyle?.interval(atZoom: zoom)
        guard opacity > 0 || interval != nil, viewport.width > 0, viewport.height > 0 else { return nil }

        let metresPerPoint = viewport.metresPerPoint
        let reduction = TerrainSamples.reduction(metresPerSample: spacing * metresPerPoint)
        // Wide enough for the shade's samples too, which are as far apart as the grid's (about 30 m) when zoomed in.
        let margin = max(spacing, 40 * Double(reduction) / metresPerPoint)
        let grids = heights.grids(covering: TerrainSamples.box(of: viewport, spacing: margin), reduction: reduction)
        guard !grids.isEmpty else { return nil }
        let heightGrids = HeightGrids(grids)

        // The heights for the shade are read no finer than the grid: read finer, each grid square would be one plane with one slope
        // and show as a facet. Zoomed in they are filled in on a smooth surface to about every three points instead.
        var shade: SceneShade?
        if let shadeStyle, opacity > 0 {
            let gridStep = grids.map { $0.latitudeStep * 111_320 }.min() ?? 30
            let shadeSpacing = max(spacing, gridStep / metresPerPoint)
            let samples = TerrainSamples(viewport: viewport, spacing: shadeSpacing, grids: heightGrids)
                .upsampled(by: Int((shadeSpacing / 3).rounded(.down)))
            shade = HillShade.shade(of: samples, metresPerPoint: metresPerPoint, style: shadeStyle, zoom: zoom, opacity: opacity)
        }
        var lines: [SceneContour] = []
        if let contourStyle, let interval {
            let samples = TerrainSamples(viewport: viewport, spacing: spacing, grids: heightGrids)
            lines = ContourTracer.contours(of: samples, interval: interval) { contourStyle.isIndex($0, interval: interval) }
        }
        guard shade != nil || !lines.isEmpty else { return nil }
        return SceneTerrain(shade: shade, contours: lines)
    }
}
