import Foundation
import GeoCore

/// The Copernicus DEM GLO-30 (question 73): a model of the earth's surface with a height every arc-second of latitude
/// (about 30 m), as open data, in one GeoTIFF file per square degree on Amazon's open data registry. A square that
/// is all sea has no file.
///
/// Its licence asks for ``attribution`` wherever heights from it are shown.
public enum CopernicusDEM {
    /// Where the files are.
    public static let baseURL = URL(string: "https://copernicus-dem-30m.s3.amazonaws.com/")!

    /// The credit the licence asks for.
    public static let attribution =
        "Heights: Copernicus DEM GLO-30, © DLR e.V. 2010–2014 and © Airbus Defence and Space GmbH 2014–2018, provided under COPERNICUS by the European Union and ESA"

    /// One square degree, named by its south-west corner.
    public struct Cell: Hashable, Sendable, Codable, Comparable {
        /// The latitude of its south edge, −90 to 89.
        public let south: Int
        /// The longitude of its west edge, −180 to 179.
        public let west: Int

        public init(south: Int, west: Int) {
            self.south = south
            self.west = west
        }

        public static func < (a: Cell, b: Cell) -> Bool { (a.south, a.west) < (b.south, b.west) }

        /// The file's name without its extension, for example `Copernicus_DSM_COG_10_N60_00_E010_00_DEM`.
        public var name: String {
            let latitude = (south < 0 ? "S" : "N") + String(format: "%02d", abs(south))
            let longitude = (west < 0 ? "W" : "E") + String(format: "%03d", abs(west))
            return "Copernicus_DSM_COG_10_\(latitude)_00_\(longitude)_00_DEM"
        }

        /// Where the file is.
        public var url: URL { baseURL.appending(path: "\(name)/\(name).tif") }
    }

    /// The squares that `box` touches, south to north and west to east. A box across the antimeridian (west > east)
    /// gives the squares on both sides.
    public static func cells(covering box: BoundingBox) -> [Cell] {
        let south = max(Int(floor(box.south)), -90), north = min(Int(ceil(box.north)) - 1, 89)
        guard south <= north else { return [] }
        func columns(_ west: Double, _ east: Double) -> [Int] {
            let first = max(Int(floor(west)), -180), last = min(Int(ceil(east)) - 1, 179)
            return first <= last ? Array(first...last) : []
        }
        let westToEast = box.west <= box.east ? columns(box.west, box.east) : columns(box.west, 180) + columns(-180, box.east)
        return (south...north).flatMap { row in westToEast.map { Cell(south: row, west: $0) } }
    }

    /// Degrees between two columns at `latitude`: the files are coarser in longitude towards the poles, so that a
    /// sample is about as wide as it is high.
    public static func longitudeStep(atLatitude latitude: Double) -> Double {
        let arcSeconds: Double
        switch abs(latitude) {
        case ..<50: arcSeconds = 1
        case ..<60: arcSeconds = 1.5
        case ..<70: arcSeconds = 2
        case ..<80: arcSeconds = 3
        case ..<85: arcSeconds = 5
        default: arcSeconds = 10
        }
        return arcSeconds / 3600
    }

    /// Degrees between two rows: one arc-second everywhere.
    public static let latitudeStep = 1.0 / 3600

    /// Why a file couldn't be fetched.
    public enum DownloadError: Error, Equatable, Sendable {
        /// The server answered with this status.
        case status(Int)
    }

    /// Downloads `cell`'s file (about 10 to 40 MB) to `destination`, replacing what is there.
    ///
    /// - Returns: `false` when the square has no file, being all sea (the registry answers 404); `destination` is then
    ///   left alone. Any other failure throws, so that a passing error isn't taken for sea, which an app may remember.
    /// - Throws: ``DownloadError``, or what the session or moving the file throws.
    public static func download(_ cell: Cell, to destination: URL, session: URLSession = .shared) async throws -> Bool {
        let (temporary, response) = try await session.download(from: cell.url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        // A square without a file: Amazon's registry answers 404.
        if status == 404 {
            try? FileManager.default.removeItem(at: temporary)
            return false
        }
        guard (200..<300).contains(status) else {
            try? FileManager.default.removeItem(at: temporary)
            throw DownloadError.status(status)
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return true
    }
}
