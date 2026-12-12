import Foundation

/// Reads the heights of a GeoTIFF elevation model on a latitude and longitude grid, as the Copernicus DEM is published
/// (``CopernicusDEM``): one band of 32-bit floats, in tiles or strips, uncompressed or deflated, with or without the
/// floating-point predictor, little- or big-endian. Only the first image is read (a cloud-optimised file's overviews
/// follow it).
///
/// Where the samples lie comes from the model tie point and pixel scale; a file that says its samples are areas
/// (`RasterPixelIsArea`) has them at the centre of each area.
public enum GeoTIFFElevationReader {
    /// Why a file can't be read.
    public enum ReadError: Error, Equatable, Sendable {
        /// Not a TIFF file, or one cut short.
        case notTIFF
        /// A TIFF this reader doesn't read: what it lacks or has.
        case unsupported(String)
        /// Compressed data that doesn't decompress to the size the file declares.
        case corrupt
    }

    /// Reads the file at `url`.
    ///
    /// - Throws: ``ReadError``, or what reading the file throws.
    public static func read(contentsOf url: URL) throws -> ElevationRaster {
        try read(Data(contentsOf: url, options: .mappedIfSafe))
    }

    /// Reads a whole GeoTIFF file held in memory.
    ///
    /// - Throws: ``ReadError``.
    public static func read(_ data: Data) throws -> ElevationRaster {
        let file = try TIFFFile(data)
        let ifd = try file.firstDirectory()
        guard let width = ifd.integer(256), let height = ifd.integer(257), width > 0, height > 0 else {
            throw ReadError.unsupported("no image size")
        }
        guard ifd.integer(258) == 32, ifd.integer(339) == 3 else { throw ReadError.unsupported("samples that aren't 32-bit floats") }
        guard (ifd.integer(277) ?? 1) == 1 else { throw ReadError.unsupported("more than one band") }
        let compression = ifd.integer(259) ?? 1
        guard compression == 1 || compression == 8 || compression == 32946 else {
            throw ReadError.unsupported("compression \(compression)")
        }
        let predictor = ifd.integer(317) ?? 1
        guard predictor == 1 || predictor == 3 else { throw ReadError.unsupported("predictor \(predictor)") }
        guard let scale = ifd.doubles(33550), scale.count >= 2, let tie = ifd.doubles(33922), tie.count >= 6 else {
            throw ReadError.unsupported("no tie point or pixel scale")
        }
        let isArea = file.rasterType(ifd) != 2

        // The image as pieces: tiles, or strips (pieces as wide as the image).
        let pieceWidth: Int, pieceHeight: Int, offsets: [Int], counts: [Int]
        if let tileWidth = ifd.integer(322), let tileHeight = ifd.integer(323), let o = ifd.integers(324), let c = ifd.integers(325) {
            (pieceWidth, pieceHeight, offsets, counts) = (tileWidth, tileHeight, o, c)
        } else if let o = ifd.integers(273), let c = ifd.integers(279) {
            (pieceWidth, pieceHeight, offsets, counts) = (width, ifd.integer(278) ?? height, o, c)
        } else {
            throw ReadError.unsupported("neither tiles nor strips")
        }
        let across = (width + pieceWidth - 1) / pieceWidth
        let down = (height + pieceHeight - 1) / pieceHeight
        guard offsets.count >= across * down, counts.count >= across * down else { throw ReadError.notTIFF }

        var heights = [Float](repeating: 0, count: width * height)
        for piece in 0..<(across * down) {
            let rowsHere = min(pieceHeight, height - (piece / across) * pieceHeight)
            // A tile is always whole; the last strip may be short.
            let storedRows = ifd.integer(322) != nil ? pieceHeight : rowsHere
            let size = pieceWidth * storedRows * 4
            guard offsets[piece] >= 0, counts[piece] >= 0, offsets[piece] + counts[piece] <= data.count else { throw ReadError.notTIFF }
            let stored = data[(data.startIndex + offsets[piece])..<(data.startIndex + offsets[piece] + counts[piece])]
            var bytes: [UInt8]
            do {
                bytes = compression == 1 ? Array(stored) : try Deflate.inflateZlib(stored, size: size)
            } catch {
                throw ReadError.corrupt
            }
            guard bytes.count >= size else { throw ReadError.corrupt }
            let values = decode(&bytes, width: pieceWidth, rows: storedRows, predictor: predictor, littleEndian: file.littleEndian)
            let top = (piece / across) * pieceHeight, left = (piece % across) * pieceWidth
            let columnsHere = min(pieceWidth, width - left)
            for row in 0..<rowsHere {
                let target = (top + row) * width + left
                let source = row * pieceWidth
                for column in 0..<columnsHere { heights[target + column] = values[source + column] }
            }
        }

        let longitudeStep = scale[0], latitudeStep = scale[1]
        // The tie point puts raster (i, j) = (tie[0], tie[1]) at (tie[3], tie[4]).
        var west = tie[3] - tie[0] * longitudeStep, north = tie[4] + tie[1] * latitudeStep
        if isArea {
            west += longitudeStep / 2
            north -= latitudeStep / 2
        }
        return ElevationRaster(
            north: north, west: west, latitudeStep: latitudeStep, longitudeStep: longitudeStep, rows: height, columns: width,
            heights: heights)
    }

    /// The floats of a piece `width` samples wide, its predictor undone.
    ///
    /// The floating-point predictor (3) stores each row's bytes split by significance, the most significant bytes of all
    /// samples first, and each byte as its difference from the one before it.
    static func decode(_ bytes: inout [UInt8], width: Int, rows: Int, predictor: Int, littleEndian: Bool) -> [Float] {
        var values = [Float](repeating: 0, count: width * rows)
        let rowBytes = width * 4
        for row in 0..<rows {
            let base = row * rowBytes
            if predictor == 3 {
                for index in (base + 1)..<(base + rowBytes) { bytes[index] = bytes[index] &+ bytes[index - 1] }
                for column in 0..<width {
                    // Most significant first, whatever the file's byte order.
                    let bits = UInt32(bytes[base + column]) << 24 | UInt32(bytes[base + width + column]) << 16
                        | UInt32(bytes[base + 2 * width + column]) << 8 | UInt32(bytes[base + 3 * width + column])
                    values[row * width + column] = Float(bitPattern: bits)
                }
            } else {
                for column in 0..<width {
                    let at = base + column * 4
                    let bits = littleEndian
                        ? UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
                        : UInt32(bytes[at]) << 24 | UInt32(bytes[at + 1]) << 16 | UInt32(bytes[at + 2]) << 8 | UInt32(bytes[at + 3])
                    values[row * width + column] = Float(bitPattern: bits)
                }
            }
        }
        return values
    }
}

/// The parts of a classic TIFF file the reader needs.
private struct TIFFFile {
    let data: Data
    let littleEndian: Bool

    init(_ data: Data) throws {
        guard data.count >= 8 else { throw GeoTIFFElevationReader.ReadError.notTIFF }
        self.data = data
        let order = (data[data.startIndex], data[data.startIndex + 1])
        if order == (0x49, 0x49) { littleEndian = true } else if order == (0x4D, 0x4D) { littleEndian = false } else {
            throw GeoTIFFElevationReader.ReadError.notTIFF
        }
        let magic = try integer(at: 2, size: 2)
        if magic == 43 { throw GeoTIFFElevationReader.ReadError.unsupported("BigTIFF") }
        guard magic == 42 else { throw GeoTIFFElevationReader.ReadError.notTIFF }
    }

    func integer(at offset: Int, size: Int) throws -> Int {
        guard offset >= 0, offset + size <= data.count else { throw GeoTIFFElevationReader.ReadError.notTIFF }
        var value = 0
        for index in 0..<size {
            let byte = Int(data[data.startIndex + offset + (littleEndian ? size - 1 - index : index)])
            value = value << 8 | byte
        }
        return value
    }

    func double(at offset: Int) throws -> Double {
        Double(bitPattern: UInt64(try integer(at: offset, size: 4)) << (littleEndian ? 0 : 32)
            | UInt64(try integer(at: offset + 4, size: 4)) << (littleEndian ? 32 : 0))
    }

    struct Directory {
        var values: [Int: [Double]] = [:]
        func integer(_ tag: Int) -> Int? { values[tag]?.first.map { Int($0) } }
        func integers(_ tag: Int) -> [Int]? { values[tag]?.map { Int($0) } }
        func doubles(_ tag: Int) -> [Double]? { values[tag] }
    }

    /// The first image's tags that hold numbers (bytes, shorts, longs, doubles); text and others are left out.
    func firstDirectory() throws -> Directory {
        let start = try integer(at: 4, size: 4)
        let count = try integer(at: start, size: 2)
        var directory = Directory()
        for index in 0..<count {
            let entry = start + 2 + index * 12
            let tag = try integer(at: entry, size: 2), type = try integer(at: entry + 2, size: 2)
            let number = try integer(at: entry + 4, size: 4)
            let size: Int
            switch type {
            case 1, 7: size = 1
            case 3: size = 2
            case 4: size = 4
            case 12: size = 8
            case 16: size = 8
            default: continue
            }
            guard number < 10_000_000 else { throw GeoTIFFElevationReader.ReadError.notTIFF }
            let at = number * size <= 4 ? entry + 8 : try integer(at: entry + 8, size: 4)
            var values: [Double] = []
            values.reserveCapacity(number)
            for item in 0..<number {
                values.append(type == 12 ? try double(at: at + item * 8) : Double(try integer(at: at + item * size, size: size)))
            }
            directory.values[tag] = values
        }
        return directory
    }

    /// `RasterTypeGeoKey` (1025): 1 for areas, 2 for points; `nil` when the file doesn't say.
    func rasterType(_ directory: Directory) -> Int? {
        guard let keys = directory.integers(34735), keys.count >= 4 else { return nil }
        for index in 0..<keys[3] where keys.count >= 8 + index * 4 {
            let at = 4 + index * 4
            if keys[at] == 1025, keys[at + 1] == 0 { return keys[at + 3] }
        }
        return nil
    }
}
