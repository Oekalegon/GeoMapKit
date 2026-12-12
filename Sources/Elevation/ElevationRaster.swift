import GeoCore

/// Heights on a regular grid of latitude and longitude, in metres above sea level: an elevation model read from a file
/// (``GeoTIFFElevationReader``), or a part of one.
///
/// Sample `(row, column)` lies at latitude `north - row × latitudeStep` and longitude `west + column × longitudeStep`:
/// rows run from north to south.
public struct ElevationRaster: Sendable {
    /// The latitude of the first row, in degrees.
    public let north: Double
    /// The longitude of the first column, in degrees.
    public let west: Double
    /// Degrees between two rows.
    public let latitudeStep: Double
    /// Degrees between two columns.
    public let longitudeStep: Double
    public let rows: Int
    public let columns: Int
    /// The heights, row after row, in metres.
    public let heights: [Float]

    /// - Precondition: `heights.count == rows × columns`, both steps above 0.
    public init(north: Double, west: Double, latitudeStep: Double, longitudeStep: Double, rows: Int, columns: Int, heights: [Float]) {
        precondition(heights.count == rows * columns && latitudeStep > 0 && longitudeStep > 0)
        self.north = north
        self.west = west
        self.latitudeStep = latitudeStep
        self.longitudeStep = longitudeStep
        self.rows = rows
        self.columns = columns
        self.heights = heights
    }

    /// The latitude of the last row.
    public var south: Double { north - Double(rows - 1) * latitudeStep }
    /// The longitude of the last column.
    public var east: Double { west + Double(columns - 1) * longitudeStep }

    /// The height at `coordinate`, between the four samples round it (bilinear), in metres; `nil` farther than one step
    /// outside the samples. Within one step outside, the nearest edge is used, so that the gap between two
    /// neighbouring files (a step wide) still has heights.
    public func height(at coordinate: Coordinate) -> Double? {
        let row = (north - coordinate.latitude) / latitudeStep
        let column = (coordinate.longitude - west) / longitudeStep
        guard row >= -1, column >= -1, row <= Double(rows), column <= Double(columns) else { return nil }
        let r = min(max(row, 0), Double(rows - 1)), c = min(max(column, 0), Double(columns - 1))
        let r0 = Int(r), c0 = Int(c)
        let r1 = min(r0 + 1, rows - 1), c1 = min(c0 + 1, columns - 1)
        let fr = r - Double(r0), fc = c - Double(c0)
        func at(_ row: Int, _ column: Int) -> Double { Double(heights[row * columns + column]) }
        let top = at(r0, c0) * (1 - fc) + at(r0, c1) * fc
        let bottom = at(r1, c0) * (1 - fc) + at(r1, c1) * fc
        return top * (1 - fr) + bottom * fr
    }
}
