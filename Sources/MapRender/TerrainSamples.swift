import Elevation
import GeoCore

/// Heights on a square grid of screen points, for the hill shade and the contour lines of one view: the shade and the lines are worked
/// out on the screen, so they follow a turned map without any further projection.
///
/// The grid reaches one sample past the view on every side, so the slope at the edge of the view has the heights round it.
struct TerrainSamples: Sendable {
    /// The screen point of sample (0, 0).
    let origin: ScreenPoint
    /// Points between two samples.
    let spacing: Double
    let columns: Int
    let rows: Int
    /// Metres, row after row from the top; `nan` where no grid has a height.
    let heights: [Float]

    init(origin: ScreenPoint, spacing: Double, columns: Int, rows: Int, heights: [Float]) {
        self.origin = origin
        self.spacing = spacing
        self.columns = columns
        self.rows = rows
        self.heights = heights
    }

    /// The heights of a view, from grids.
    ///
    /// - Parameters:
    ///   - viewport: The view.
    ///   - spacing: Points between two samples.
    ///   - grids: The grids to read; the first that covers a place gives its height.
    init(viewport: MapViewport, spacing: Double, grids: HeightGrids) {
        let columns = Int((viewport.width / spacing).rounded(.up)) + 3
        let rows = Int((viewport.height / spacing).rounded(.up)) + 3
        let origin = ScreenPoint(x: -spacing, y: -spacing)
        var heights = [Float](repeating: .nan, count: columns * rows)
        for row in 0..<rows {
            let y = origin.y + Double(row) * spacing
            for column in 0..<columns {
                let point = ScreenPoint(x: origin.x + Double(column) * spacing, y: y)
                if let height = grids.height(at: viewport.coordinate(at: point)) { heights[row * columns + column] = Float(height) }
            }
        }
        self.init(origin: origin, spacing: spacing, columns: columns, rows: rows, heights: heights)
    }

    /// The samples `factor` times as close along each axis, the heights between them on a smooth surface (Catmull-Rom), so that a slope
    /// changes gradually inside a grid square instead of being one plane: the hill shade worked out on them has no facets. A sample
    /// next to one without a height has none either.
    func upsampled(by factor: Int) -> TerrainSamples {
        guard factor > 1, columns >= 2, rows >= 2 else { return self }
        let wide = (columns - 1) * factor + 1, tall = (rows - 1) * factor + 1
        func curve(_ p0: Float, _ p1: Float, _ p2: Float, _ p3: Float, _ t: Float) -> Float {
            let t2 = t * t
            return 0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t2 * t)
        }
        // Along the rows first, then down the columns.
        var across = [Float](repeating: .nan, count: wide * rows)
        for row in 0..<rows {
            let base = row * columns
            for column in 0..<wide {
                let left = min(column / factor, columns - 2), t = Float(column - left * factor) / Float(factor)
                across[row * wide + column] = curve(
                    heights[base + max(left - 1, 0)], heights[base + left], heights[base + left + 1],
                    heights[base + min(left + 2, columns - 1)], t)
            }
        }
        var result = [Float](repeating: .nan, count: wide * tall)
        for row in 0..<tall {
            let top = min(row / factor, rows - 2), t = Float(row - top * factor) / Float(factor)
            for column in 0..<wide {
                result[row * wide + column] = curve(
                    across[max(top - 1, 0) * wide + column], across[top * wide + column], across[(top + 1) * wide + column],
                    across[min(top + 2, rows - 1) * wide + column], t)
            }
        }
        return TerrainSamples(origin: origin, spacing: spacing / Double(factor), columns: wide, rows: tall, heights: result)
    }

    /// The height of a sample.
    subscript(row: Int, column: Int) -> Float { heights[row * columns + column] }

    /// The area the view shows, with the samples outside it: the corners of the grid on the map. A turned view gives the box round it.
    static func box(of viewport: MapViewport, spacing: Double) -> BoundingBox {
        let corners = [
            ScreenPoint(x: -2 * spacing, y: -2 * spacing), ScreenPoint(x: viewport.width + 2 * spacing, y: -2 * spacing),
            ScreenPoint(x: -2 * spacing, y: viewport.height + 2 * spacing),
            ScreenPoint(x: viewport.width + 2 * spacing, y: viewport.height + 2 * spacing),
        ].map(viewport.coordinate(at:))
        return BoundingBox(
            south: corners.map(\.latitude).min()!, west: corners.map(\.longitude).min()!, north: corners.map(\.latitude).max()!,
            east: corners.map(\.longitude).max()!)
    }

    /// How many grid steps to a sample, as a power of two: 1 when a sample is at most two steps of the Copernicus model (about 30 m)
    /// apart, up to 32 when zoomed far out.
    static func reduction(metresPerSample: Double) -> Int {
        var reduction = 1
        while reduction < 32, Double(reduction * 2) * 30 <= metresPerSample / 2 { reduction *= 2 }
        return reduction
    }
}
