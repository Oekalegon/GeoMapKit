import FeatureStore

/// One feature of a Natural Earth file, with the properties the overview uses.
struct NaturalEarthFeature {
    /// The geometry, in 1e-7 degrees.
    enum Shape {
        case point(PackedPoint)
        /// Open lines.
        case lines([[PackedPoint]])
        /// Polygons, each a list of closed rings: the outer ring first, then the holes.
        case polygons([[[PackedPoint]]])
    }

    var shape: Shape
    /// The `name` (or `NAME`) property.
    var name: String?
    /// The people of a place (`pop_max`) or of a country (`POP_EST`), if the file says.
    var population: Int?
    /// Whether a place is the capital of its country (`adm0cap`).
    var isCapital: Bool
    /// The `LABELRANK` property of a country: 1 for the largest, drawn first and at the lowest zoom.
    var labelRank: Int?
}
