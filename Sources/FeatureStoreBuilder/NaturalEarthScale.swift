/// The scale of a Natural Earth data set: the larger the number, the coarser the data.
///
/// Natural Earth makes each theme at three scales. The scale is part of the file name (`ne_50m_coastline.geojson`) and says how much
/// the lines are generalised: 110m is for a map of the whole world on one screen, 50m for a continent, 10m for a country.
public enum NaturalEarthScale: String, Sendable, CaseIterable {
    /// 1:110 million, the coarsest.
    case m110 = "110m"
    /// 1:50 million.
    case m50 = "50m"
    /// 1:10 million, the finest.
    case m10 = "10m"
}
