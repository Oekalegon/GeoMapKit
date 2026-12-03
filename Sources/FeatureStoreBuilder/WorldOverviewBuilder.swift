import FeatureStore
import Foundation
import GeoCore

/// Makes a small map of the whole world from Natural Earth data (question 67).
///
/// The overview is one store file in the normal format, with one band (the overview band) and cells of a coarse storage zoom, so
/// `FeatureStoreFile`, `MapView` and the map library open it like any other map. It holds the sea (as one area with the land cut
/// out), the coast, lakes, rivers, the borders of countries, their names and the larger places with their population, all in the classes the
/// standard style already draws. Nothing is made up: the file shows what Natural Earth has, simplified to half a pixel at ``topZoom``,
/// and the coarser the scale the sooner the lines look angular when zoomed in.
///
/// Natural Earth is in the public domain; see ``attribution``.
public struct WorldOverviewBuilder: Sendable {
    /// The credit written into the file.
    public static let attribution = "Made with Natural Earth, public domain (naturalearthdata.com)"
    /// The zoom of the cells (32 columns by 32 rows).
    public static let defaultStorageZoom = 5
    /// The highest zoom the geometry is simplified for.
    public static let defaultTopZoom = 7

    /// The scale of the Natural Earth files.
    public let scale: NaturalEarthScale
    /// The zoom of the cells, 1 to 8.
    public let storageZoom: Int
    /// The highest zoom that the geometry is simplified for: lines are simplified to half a pixel of a 256-pixel tile at this zoom.
    public let topZoom: Int
    /// The date of the data, recorded in the file, or `nil` if unknown.
    public let sourceDate: Date?

    /// Creates a builder.
    ///
    /// - Parameters:
    ///   - scale: The scale of the Natural Earth files; 50m is the default.
    ///   - storageZoom: The zoom of the cells.
    ///   - topZoom: The zoom the geometry is simplified for.
    ///   - sourceDate: The date of the data.
    public init(
        scale: NaturalEarthScale = .m50, storageZoom: Int = defaultStorageZoom, topZoom: Int = defaultTopZoom, sourceDate: Date? = nil
    ) {
        self.scale = scale
        self.storageZoom = min(max(storageZoom, 1), 8)
        self.topZoom = min(max(topZoom, 1), 12)
        self.sourceDate = sourceDate
    }

    /// Reads the Natural Earth files in a folder and builds the overview.
    ///
    /// - Parameter folder: The folder with the GeoJSON files (`ne_50m_ocean.geojson` and so on). Only the ocean is required.
    /// - Returns: The file and a report.
    /// - Throws: ``WorldOverviewError`` if the ocean is missing or a file cannot be read.
    ///
    /// The whole of each file is read as JSON, so the 10m files (tens of MB each) need several times their size in memory.
    public func build(fromFolder folder: URL) throws -> WorldOverviewResult {
        var layers: [NaturalEarthLayer: [NaturalEarthFeature]] = [:]
        var report = WorldOverviewReport()
        for layer in NaturalEarthLayer.allCases {
            let name = layer.fileName(scale: scale)
            let url = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else {
                if layer.isRequired { throw WorldOverviewError.missingFile(name) }
                report.missingFiles.append(name)
                continue
            }
            let data = try Data(contentsOf: url)
            let features =
                layer == .countries
                ? try NaturalEarthReader.readLabels(data, fileName: name, skipped: &report.featuresSkipped)
                : try NaturalEarthReader.read(data, fileName: name, skipped: &report.featuresSkipped)
            report.featuresRead[name] = features.count
            layers[layer] = features
        }
        return try build(layers: layers, report: report)
    }

    /// Builds the overview from features that are read already.
    func build(layers: [NaturalEarthLayer: [NaturalEarthFeature]], report start: WorldOverviewReport) throws -> WorldOverviewResult {
        let writer = FeatureStoreWriter(
            storageZoom: storageZoom, boundingBox: Self.worldBox(), attribution: Self.attribution, sourceDate: sourceDate,
            classifierVersion: FeatureClassifier.version)
        var emitter = WorldOverviewEmitter(writer: writer, tolerance: 0.5 * 2 * .pi / (256 * pow(2, Double(topZoom))))
        // The order of the layers decides the IDs only; the style decides what is drawn over what.
        for layer in NaturalEarthLayer.allCases {
            guard let features = layers[layer] else { continue }
            try emitter.emit(features, layer: layer)
        }
        var report = start
        let data = try emitter.writer.data()
        report.cells = emitter.writer.cellCount
        report.pieces = emitter.pieces
        report.vertices = emitter.vertices
        report.piecesByClass = emitter.piecesByClass
        report.bytes = data.count
        return WorldOverviewResult(data: data, report: report)
    }

    private static func worldBox() -> BoundingBox {
        BoundingBox(south: -85.0511287, west: -180, north: 85.0511287, east: 180)
    }
}
