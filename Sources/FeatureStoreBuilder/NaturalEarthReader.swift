import FeatureStore
import Foundation

/// Reads the GeoJSON files of Natural Earth.
///
/// Only what the overview needs is read: points, lines and polygons (and their multi forms), the name, and the population of a place.
/// A feature with no geometry, an empty `MultiPoint` or a geometry of another type (a `GeometryCollection`) is skipped and counted. A
/// `MultiPoint` is read as its first position. Latitudes are limited to the Web Mercator range, because the cells of the store end there (Natural Earth goes to the poles).
enum NaturalEarthReader {
    /// The highest latitude of the Web Mercator grid, in 1e-7 degrees.
    static let maximumLatitude: Int32 = 850_511_287

    static func read(_ data: Data, fileName: String) throws -> [NaturalEarthFeature] {
        var skipped = 0
        return try read(data, fileName: fileName, skipped: &skipped)
    }

    /// Reads the features of a file; `skipped` counts those that were left out (see the type).
    static func read(_ data: Data, fileName: String, skipped: inout Int) throws -> [NaturalEarthFeature] {
        func invalid(_ reason: String) -> WorldOverviewError { .invalidFile(name: fileName, reason: reason) }
        let features = try featureList(data, fileName: fileName)
        var result: [NaturalEarthFeature] = []
        for feature in features {
            guard let geometry = feature["geometry"] as? [String: Any], let type = geometry["type"] as? String,
                let coordinates = geometry["coordinates"]
            else {
                skipped += 1
                continue
            }
            let properties = feature["properties"] as? [String: Any] ?? [:]
            let shape: NaturalEarthFeature.Shape
            switch type {
            case "Point": shape = .point(try point(coordinates, invalid))
            case "MultiPoint":
                guard let first = (coordinates as? [Any])?.first else {
                    skipped += 1
                    continue
                }
                shape = .point(try point(first, invalid))
            case "LineString": shape = .lines([try line(coordinates, invalid)])
            case "MultiLineString": shape = .lines(try list(coordinates, invalid).map { try line($0, invalid) })
            case "Polygon": shape = .polygons([try list(coordinates, invalid).map { try line($0, invalid) }])
            case "MultiPolygon":
                shape = .polygons(try list(coordinates, invalid).map { polygon in try list(polygon, invalid).map { try line($0, invalid) } })
            default:
                skipped += 1
                continue
            }
            let name = (properties["name"] ?? properties["NAME"]) as? String
            result.append(
                NaturalEarthFeature(
                    shape: shape, name: name?.isEmpty == false ? name : nil,
                    population: (properties["pop_max"] as? NSNumber)?.intValue,
                    isCapital: (properties["adm0cap"] as? NSNumber)?.intValue == 1))
        }
        return result
    }

    /// Reads the countries of a file as one point each: the label point (`LABEL_X`, `LABEL_Y`), the name, the population (`POP_EST`) and the label rank.
    ///
    /// The polygons are not read, which keeps the memory down (they are most of the file). A country without a name or a label point is
    /// skipped and counted.
    static func readLabels(_ data: Data, fileName: String, skipped: inout Int) throws -> [NaturalEarthFeature] {
        let features = try featureList(data, fileName: fileName)
        var result: [NaturalEarthFeature] = []
        for feature in features {
            // The names of the properties are upper case in the files of the repository and lower case in some copies.
            let properties = Dictionary(
                ((feature["properties"] as? [String: Any]) ?? [:]).map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
            guard let name = properties["name"] as? String, !name.isEmpty, let x = (properties["label_x"] as? NSNumber)?.doubleValue,
                let y = (properties["label_y"] as? NSNumber)?.doubleValue, x.isFinite, y.isFinite
            else {
                skipped += 1
                continue
            }
            // `point` holds a latitude outside the Mercator range at its edge; the label points of Natural Earth all lie inside it.
            let point = try point([x, y], { .invalidFile(name: fileName, reason: $0) })
            result.append(
                NaturalEarthFeature(
                    shape: .point(point), name: name, population: (properties["pop_est"] as? NSNumber)?.intValue, isCapital: false,
                    labelRank: (properties["labelrank"] as? NSNumber)?.intValue))
        }
        return result
    }

    /// The features of a GeoJSON file, as the dictionaries JSON gives.
    private static func featureList(_ data: Data, fileName: String) throws -> [[String: Any]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let features = root["features"] as? [[String: Any]]
        else { throw WorldOverviewError.invalidFile(name: fileName, reason: "no list of features") }
        return features
    }

    private static func list(_ value: Any, _ invalid: (String) -> WorldOverviewError) throws -> [Any] {
        guard let array = value as? [Any] else { throw invalid("coordinates are not a list") }
        return array
    }

    private static func line(_ value: Any, _ invalid: (String) -> WorldOverviewError) throws -> [PackedPoint] {
        try list(value, invalid).map { try point($0, invalid) }
    }

    private static func point(_ value: Any, _ invalid: (String) -> WorldOverviewError) throws -> PackedPoint {
        guard let pair = value as? [Any], pair.count >= 2, let longitude = (pair[0] as? NSNumber)?.doubleValue,
            let latitude = (pair[1] as? NSNumber)?.doubleValue, longitude.isFinite, latitude.isFinite
        else { throw invalid("a position is not two numbers") }
        let x = Int32((min(max(longitude, -180), 180) * 1e7).rounded())
        let y = min(max(Int32((min(max(latitude, -90), 90) * 1e7).rounded()), -maximumLatitude), maximumLatitude)
        return PackedPoint(longitude: x, latitude: y)
    }
}
