import Foundation
import GeoCore

/// The heights of one area, small enough to keep with a map block and send to a phone (question 73): a grid of
/// latitude and longitude in half metres, stored with each row as differences and deflated, about 1 to 2 MB for a
/// block of zoom 9.
///
/// Made from the Copernicus files of the area (``make(box:rasters:)``); read with ``init(data:)``, written with
/// ``encoded()``.
public struct HeightGrid: Sendable, Equatable {
    /// The latitude of the first row, in degrees.
    public let north: Double
    /// The longitude of the first column, in degrees.
    public let west: Double
    public let latitudeStep: Double
    public let longitudeStep: Double
    public let rows: Int
    public let columns: Int
    /// Half metres, row after row.
    let halfMetres: [Int16]

    /// The largest height a grid holds, in metres; higher is stored as this.
    public static let highest = Double(Int16.max) / 2

    init(north: Double, west: Double, latitudeStep: Double, longitudeStep: Double, rows: Int, columns: Int, halfMetres: [Int16]) {
        self.north = north
        self.west = west
        self.latitudeStep = latitudeStep
        self.longitudeStep = longitudeStep
        self.rows = rows
        self.columns = columns
        self.halfMetres = halfMetres
    }

    /// The area it covers.
    public var box: BoundingBox {
        BoundingBox(
            south: north - Double(rows - 1) * latitudeStep, west: west,
            north: north, east: west + Double(columns - 1) * longitudeStep)
    }

    /// The grid of `box`, at the steps of the Copernicus files there, from the files of the squares it touches.
    ///
    /// - Parameters:
    ///   - box: The area, such as a map block's.
    ///   - rasters: The files of the squares `box` touches that have one; a square without a file is sea, height 0.
    public static func make(box: BoundingBox, rasters: [ElevationRaster]) -> HeightGrid {
        let latitudeStep = CopernicusDEM.latitudeStep
        let longitudeStep = CopernicusDEM.longitudeStep(atLatitude: (box.north + box.south) / 2)
        let rows = max(Int(((box.north - box.south) / latitudeStep).rounded(.up)) + 1, 2)
        let columns = max(Int(((box.east - box.west) / longitudeStep).rounded(.up)) + 1, 2)
        var halfMetres = [Int16](repeating: 0, count: rows * columns)
        // The raster a sample lies in, kept from one sample to the next: neighbours are mostly in the same file.
        var last: ElevationRaster?
        for row in 0..<rows {
            let latitude = box.north - Double(row) * latitudeStep
            for column in 0..<columns {
                let coordinate = Coordinate(latitude: latitude, longitude: box.west + Double(column) * longitudeStep)
                var height = last?.height(at: coordinate)
                if height == nil, let found = rasters.first(where: { $0.height(at: coordinate) != nil }) {
                    last = found
                    height = found.height(at: coordinate)
                }
                halfMetres[row * columns + column] = Self.stored(height ?? 0)
            }
        }
        return HeightGrid(
            north: box.north, west: box.west, latitudeStep: latitudeStep, longitudeStep: longitudeStep, rows: rows, columns: columns,
            halfMetres: halfMetres)
    }

    static func stored(_ metres: Double) -> Int16 {
        Int16(max(min((metres * 2).rounded(), Double(Int16.max)), Double(Int16.min)))
    }

    /// The height at `coordinate`, between the four samples round it, in metres; `nil` outside the grid.
    public func height(at coordinate: Coordinate) -> Double? {
        let row = (north - coordinate.latitude) / latitudeStep
        let column = (coordinate.longitude - west) / longitudeStep
        guard row >= 0, column >= 0, row <= Double(rows - 1), column <= Double(columns - 1) else { return nil }
        let r0 = min(Int(row), rows - 2), c0 = min(Int(column), columns - 2)
        let fr = row - Double(r0), fc = column - Double(c0)
        func at(_ r: Int, _ c: Int) -> Double { Double(halfMetres[r * columns + c]) / 2 }
        let top = at(r0, c0) * (1 - fc) + at(r0, c0 + 1) * fc
        let bottom = at(r0 + 1, c0) * (1 - fc) + at(r0 + 1, c0 + 1) * fc
        return top * (1 - fr) + bottom * fr
    }

    // MARK: - The file

    /// Why data isn't a height grid.
    public enum ReadError: Error, Equatable, Sendable {
        case notHeightGrid
        /// Made by a later version.
        case unknownVersion(Int)
        case corrupt
    }

    static let magic: [UInt8] = Array("GMKH".utf8)
    static let version = 1
    /// Magic, version, rows, columns and four doubles.
    static let headerSize = 4 + 2 + 4 + 4 + 4 * 8

    /// The grid as a file: a header (`GMKH`, version 1, rows, columns, north, west and the two steps, little-endian)
    /// and the heights, each row as its first value and then differences, deflated.
    public func encoded() throws -> Data {
        var header = Data(Self.magic)
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
        put(UInt16(Self.version))
        put(UInt32(rows))
        put(UInt32(columns))
        for value in [north, west, latitudeStep, longitudeStep] { put(value.bitPattern) }
        var bytes = [UInt8]()
        bytes.reserveCapacity(halfMetres.count * 2)
        for row in 0..<rows {
            var previous: Int16 = 0
            for column in 0..<columns {
                let value = halfMetres[row * columns + column]
                let difference = UInt16(bitPattern: value &- previous)
                previous = value
                bytes.append(UInt8(difference & 0xFF))
                bytes.append(UInt8(difference >> 8))
            }
        }
        return header + (try Deflate.deflateRaw(bytes))
    }

    /// Reads a grid written by ``encoded()``.
    ///
    /// - Throws: ``ReadError``.
    public init(data: Data) throws {
        guard data.count > Self.headerSize, Array(data.prefix(4)) == Self.magic else { throw ReadError.notHeightGrid }
        let bytes = [UInt8](data.prefix(Self.headerSize))
        func integer(_ offset: Int, _ size: Int) -> UInt64 {
            (0..<size).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + $1]) << (8 * UInt64($1)) }
        }
        let version = Int(integer(4, 2))
        guard version == Self.version else { throw ReadError.unknownVersion(version) }
        let rows = Int(integer(6, 4)), columns = Int(integer(10, 4))
        // Each on its own first: two 32-bit counts multiplied can overflow.
        guard (2...100_000_000).contains(rows), (2...100_000_000).contains(columns), rows * columns <= 100_000_000 else {
            throw ReadError.corrupt
        }
        let doubles = (0..<4).map { Double(bitPattern: integer(14 + $0 * 8, 8)) }
        let packed: [UInt8]
        do {
            packed = try Deflate.inflateRaw(data.dropFirst(Self.headerSize), size: rows * columns * 2)
        } catch {
            throw ReadError.corrupt
        }
        var halfMetres = [Int16](repeating: 0, count: rows * columns)
        for row in 0..<rows {
            var previous: Int16 = 0
            for column in 0..<columns {
                let index = row * columns + column
                let difference = Int16(bitPattern: UInt16(packed[index * 2]) | UInt16(packed[index * 2 + 1]) << 8)
                previous = previous &+ difference
                halfMetres[index] = previous
            }
        }
        guard doubles[2] > 0, doubles[3] > 0 else { throw ReadError.corrupt }
        self.init(
            north: doubles[0], west: doubles[1], latitudeStep: doubles[2], longitudeStep: doubles[3], rows: rows, columns: columns,
            halfMetres: halfMetres)
    }
}

extension HeightGrid {
    /// The grid with one sample in `factor` along each axis, each the mean of the samples round it, for drawing the land zoomed out:
    /// `factor × factor` times smaller. The box stays nearly the same (the last row and column may fall a little short).
    ///
    /// - Parameter factor: 1 or more; 1 gives the grid itself.
    public func reduced(by factor: Int) -> HeightGrid {
        guard factor > 1, rows > factor, columns > factor else { return self }
        let newRows = (rows - 1) / factor + 1, newColumns = (columns - 1) / factor + 1
        var values = [Int16](repeating: 0, count: newRows * newColumns)
        let half = factor / 2
        for row in 0..<newRows {
            let rowRange = max(0, row * factor - half)...min(rows - 1, row * factor + half)
            for column in 0..<newColumns {
                let columnRange = max(0, column * factor - half)...min(columns - 1, column * factor + half)
                var sum = 0, count = 0
                for r in rowRange {
                    let start = r * columns
                    for c in columnRange {
                        sum += Int(halfMetres[start + c])
                        count += 1
                    }
                }
                values[row * newColumns + column] = Int16(sum / count)
            }
        }
        return HeightGrid(
            north: north, west: west, latitudeStep: latitudeStep * Double(factor), longitudeStep: longitudeStep * Double(factor),
            rows: newRows, columns: newColumns, halfMetres: values)
    }
}

/// The height grids an app holds, as one: the height at a place from the grid that covers it.
public struct HeightGrids: Sendable {
    public let grids: [HeightGrid]

    public init(_ grids: [HeightGrid]) {
        self.grids = grids
    }

    /// The height at `coordinate` in metres, from the first grid that covers it; `nil` where none does.
    public func height(at coordinate: Coordinate) -> Double? {
        for grid in grids {
            if let height = grid.height(at: coordinate) { return height }
        }
        return nil
    }
}
