/// A theme of Natural Earth that the world overview is made from, and the file it is in.
enum NaturalEarthLayer: CaseIterable {
    /// The sea: the world minus the land, as polygons.
    case ocean
    /// The coast, as lines.
    case coastline
    /// Lakes, as polygons.
    case lakes
    /// Rivers, as lines.
    case rivers
    /// The borders between countries on land, as lines.
    case borders
    /// Cities and towns, as points with a population.
    case places
    /// The names of countries, at their label points (the polygons are not read).
    case countries

    /// The file name of the layer at a scale, as it is in the `geojson` folder of `nvkelso/natural-earth-vector`.
    func fileName(scale: NaturalEarthScale) -> String {
        let theme: String
        switch self {
        case .ocean: theme = "ocean"
        case .coastline: theme = "coastline"
        case .lakes: theme = "lakes"
        case .rivers: theme = "rivers_lake_centerlines"
        case .borders: theme = "admin_0_boundary_lines_land"
        case .places: theme = "populated_places_simple"
        case .countries: theme = "admin_0_countries"
        }
        return "ne_\(scale.rawValue)_\(theme).geojson"
    }

    /// Whether the overview cannot be made without the layer: the sea is the base of the map, the rest adds to it.
    var isRequired: Bool { self == .ocean }
}
