import Foundation
import GeoCore
import Testing

@testable import Elevation

/// Heights from an elevation model (question 73).
@Suite("Elevation")
struct ElevationTests {
    // MARK: - Making small GeoTIFF files

    /// A GeoTIFF of `heights` (rows × columns, north first), with sample (0, 0) at `north`, `west`.
    private static func geoTIFF(
        heights: [[Float]], north: Double, west: Double, step: (latitude: Double, longitude: Double),
        tile: Int? = nil, deflated: Bool = false, predictor: Int = 1, littleEndian: Bool = true, isArea: Bool = false
    ) throws -> Data {
        let rows = heights.count, columns = heights[0].count
        var file = Data()
        func put(_ value: UInt64, _ size: Int, into data: inout Data) {
            for index in 0..<size {
                let shift = littleEndian ? index : size - 1 - index
                data.append(UInt8((value >> (8 * UInt64(shift))) & 0xFF))
            }
        }
        // Pieces: tiles of `tile`, or one strip.
        let pieceWidth = tile ?? columns, pieceHeight = tile ?? rows
        let across = (columns + pieceWidth - 1) / pieceWidth, down = (rows + pieceHeight - 1) / pieceHeight
        var pieces: [Data] = []
        for piece in 0..<(across * down) {
            let top = (piece / across) * pieceHeight, left = (piece % across) * pieceWidth
            var bytes = [UInt8]()
            for row in 0..<pieceHeight {
                var rowBytes = [UInt8]()
                let values = (0..<pieceWidth).map { column -> Float in
                    let r = top + row, c = left + column
                    return r < rows && c < columns ? heights[r][c] : 0
                }
                if predictor == 3 {
                    // Most significant bytes of all samples first, then differences.
                    var planes = [UInt8](repeating: 0, count: pieceWidth * 4)
                    for (column, value) in values.enumerated() {
                        let bits = value.bitPattern
                        for plane in 0..<4 { planes[plane * pieceWidth + column] = UInt8((bits >> UInt32(24 - 8 * plane)) & 0xFF) }
                    }
                    rowBytes = planes
                    for index in stride(from: rowBytes.count - 1, to: 0, by: -1) { rowBytes[index] = rowBytes[index] &- rowBytes[index - 1] }
                } else {
                    for value in values {
                        var data = Data()
                        put(UInt64(value.bitPattern), 4, into: &data)
                        rowBytes += data
                    }
                }
                bytes += rowBytes
            }
            pieces.append(deflated ? Data([0x78, 0x9C]) + (try Deflate.deflateRaw(bytes)) + Data([0, 0, 0, 0]) : Data(bytes))
        }
        // Header, then the pieces, then the values that don't fit an entry, then the directory.
        file.append(contentsOf: littleEndian ? [0x49, 0x49] : [0x4D, 0x4D])
        put(42, 2, into: &file)
        put(0, 4, into: &file)
        var offsets: [Int] = []
        for piece in pieces {
            offsets.append(file.count)
            file.append(piece)
        }
        func array(_ values: [UInt64], _ size: Int) -> Int {
            let at = file.count
            for value in values { put(value, size, into: &file) }
            return at
        }
        let offsetsAt = array(offsets.map(UInt64.init), 4)
        let countsAt = array(pieces.map { UInt64($0.count) }, 4)
        let scaleAt = array([step.longitude, step.latitude, 0].map(\.bitPattern), 8)
        let tieAt = array([0, 0, 0, west, north, 0].map(\.bitPattern), 8)
        let keysAt = array([1, 1, 0, 1, 1025, 0, 1, isArea ? 1 : 2], 2)
        // Entries: tag, type, count, value or offset.
        var entries: [(Int, Int, Int, UInt64)] = [
            (256, 3, 1, UInt64(columns)), (257, 3, 1, UInt64(rows)), (258, 3, 1, 32), (259, 3, 1, deflated ? 8 : 1),
            (277, 3, 1, 1), (317, 3, 1, UInt64(predictor)), (339, 3, 1, 3),
            (33550, 12, 3, UInt64(scaleAt)), (33922, 12, 6, UInt64(tieAt)), (34735, 3, 8, UInt64(keysAt)),
        ]
        if let tile {
            entries += [(322, 3, 1, UInt64(tile)), (323, 3, 1, UInt64(tile)), (324, 4, pieces.count, UInt64(offsetsAt)), (325, 4, pieces.count, UInt64(countsAt))]
        } else {
            entries += [(273, 4, 1, UInt64(offsets[0])), (278, 3, 1, UInt64(rows)), (279, 4, 1, UInt64(pieces[0].count))]
        }
        entries.sort { $0.0 < $1.0 }
        let directory = file.count
        put(UInt64(entries.count), 2, into: &file)
        for (tag, type, count, value) in entries {
            put(UInt64(tag), 2, into: &file)
            put(UInt64(type), 2, into: &file)
            put(UInt64(count), 4, into: &file)
            // A single short sits at the start of the 4 bytes.
            if type == 3, count == 1 {
                put(value, 2, into: &file)
                put(0, 2, into: &file)
            } else {
                put(value, 4, into: &file)
            }
        }
        put(0, 4, into: &file)
        var header = Data()
        put(UInt64(directory), 4, into: &header)
        file.replaceSubrange(4..<8, with: header)
        return file
    }

    /// 40 × 30 heights that change from sample to sample, north first.
    private static let ramp: [[Float]] = (0..<40).map { row in (0..<30).map { column in Float(100 + row * 3) - Float(column) * 0.5 + 0.25 } }

    // MARK: - Reading

    @Test("A deflated, tiled file with the floating-point predictor reads back sample for sample, tiles cut at the edges")
    func tiled() throws {
        let data = try Self.geoTIFF(heights: Self.ramp, north: 61, west: 10, step: (1.0 / 3600, 2.0 / 3600), tile: 16, deflated: true, predictor: 3)
        let raster = try GeoTIFFElevationReader.read(data)
        #expect(raster.rows == 40 && raster.columns == 30)
        #expect(raster.heights == Self.ramp.flatMap { $0 })
        #expect(raster.north == 61 && raster.west == 10)
    }

    @Test("An uncompressed big-endian strip reads the same, and samples that are areas lie at their centres")
    func strip() throws {
        let data = try Self.geoTIFF(heights: Self.ramp, north: 61, west: 10, step: (0.01, 0.01), littleEndian: false, isArea: true)
        let raster = try GeoTIFFElevationReader.read(data)
        #expect(raster.heights == Self.ramp.flatMap { $0 })
        #expect(abs(raster.north - 60.995) < 1e-12 && abs(raster.west - 10.005) < 1e-12)
    }

    @Test("Not a TIFF, or one the reader doesn't read, says why")
    func notRead() throws {
        #expect(throws: GeoTIFFElevationReader.ReadError.notTIFF) { try GeoTIFFElevationReader.read(Data("hello, world".utf8)) }
        var data = try Self.geoTIFF(heights: Self.ramp, north: 61, west: 10, step: (0.01, 0.01))
        data.replaceSubrange(2..<4, with: [43, 0])
        #expect(throws: GeoTIFFElevationReader.ReadError.unsupported("BigTIFF")) { try GeoTIFFElevationReader.read(data) }
    }

    @Test("A raster's height is between the four samples round it, and at its edge within a step outside")
    func rasterHeight() throws {
        let raster = ElevationRaster(north: 1, west: 0, latitudeStep: 1, longitudeStep: 1, rows: 2, columns: 2, heights: [10, 20, 30, 40])
        #expect(raster.height(at: Coordinate(latitude: 1, longitude: 0)) == 10)
        #expect(raster.height(at: Coordinate(latitude: 0.5, longitude: 0.5)) == 25)
        #expect(raster.height(at: Coordinate(latitude: 0, longitude: 1)) == 40)
        #expect(raster.height(at: Coordinate(latitude: -0.5, longitude: 0)) == 30, "half a step south: the south edge")
        #expect(raster.height(at: Coordinate(latitude: -1.5, longitude: 0)) == nil)
    }

    // MARK: - Copernicus

    @Test("The squares a box touches and their files' names")
    func cells() {
        let cells = CopernicusDEM.cells(covering: BoundingBox(south: 59.8, west: 10.2, north: 60.3, east: 11.1))
        #expect(cells == [
            .init(south: 59, west: 10), .init(south: 59, west: 11), .init(south: 60, west: 10), .init(south: 60, west: 11),
        ])
        #expect(CopernicusDEM.Cell(south: 60, west: 10).name == "Copernicus_DSM_COG_10_N60_00_E010_00_DEM")
        #expect(CopernicusDEM.Cell(south: -1, west: -80).name == "Copernicus_DSM_COG_10_S01_00_W080_00_DEM")
        #expect(CopernicusDEM.Cell(south: 60, west: 10).url.absoluteString
            == "https://copernicus-dem-30m.s3.amazonaws.com/Copernicus_DSM_COG_10_N60_00_E010_00_DEM/Copernicus_DSM_COG_10_N60_00_E010_00_DEM.tif")
        // Across the antimeridian, both sides.
        #expect(CopernicusDEM.cells(covering: BoundingBox(south: 10.5, west: 179.5, north: 10.7, east: -179.5)).map(\.west) == [179, -180])
        #expect(CopernicusDEM.longitudeStep(atLatitude: 52) == 1.5 / 3600)
        #expect(CopernicusDEM.longitudeStep(atLatitude: -65) == 2.0 / 3600)
    }

    @Test(
        "A real Copernicus file reads as the Python check read it",
        .enabled(if: ProcessInfo.processInfo.environment["GEOMAPKIT_COPERNICUS_N60E010"] != nil))
    func realFile() throws {
        let url = URL(fileURLWithPath: ProcessInfo.processInfo.environment["GEOMAPKIT_COPERNICUS_N60E010"]!)
        let raster = try GeoTIFFElevationReader.read(contentsOf: url)
        #expect(raster.rows == 3600 && raster.columns == 1800)
        #expect(raster.north == 61 && raster.west == 10)
        #expect(raster.heights.prefix(5).map { ($0 * 10).rounded() / 10 } == [420.0, 418.6, 419.8, 418.2, 412.7])
    }

    // MARK: - Height grids

    @Test("A grid samples the files over its box, at their steps; where no file is, it's sea")
    func grid() throws {
        let raster = ElevationRaster(
            north: 61, west: 10, latitudeStep: 1.0 / 3600, longitudeStep: 2.0 / 3600, rows: 3601, columns: 1801,
            heights: (0..<(3601 * 1801)).map { Float(($0 / 1801) % 1000) })
        let box = BoundingBox(south: 60.99, west: 10.5, north: 61, east: 10.51)
        let grid = HeightGrid.make(box: box, rasters: [raster])
        #expect(grid.rows == 37 && grid.columns == 19)
        #expect(grid.height(at: Coordinate(latitude: 61, longitude: 10.5)) == 0)
        #expect(abs((grid.height(at: Coordinate(latitude: 60.995, longitude: 10.505)) ?? -1) - 18) < 0.5)
        #expect(grid.height(at: Coordinate(latitude: 62, longitude: 10.5)) == nil)
        let sea = HeightGrid.make(box: box, rasters: [])
        #expect(sea.height(at: Coordinate(latitude: 60.995, longitude: 10.505)) == 0)
    }

    @Test("A grid keeps heights to the half metre and reads back as it was written")
    func file() throws {
        let raster = ElevationRaster(
            north: 52.1, west: 5.1, latitudeStep: 1.0 / 3600, longitudeStep: 1.5 / 3600, rows: 400, columns: 300,
            heights: (0..<120_000).map { Float(sin(Double($0) / 50) * 300 + 400) })
        let grid = HeightGrid.make(box: BoundingBox(south: 52.05, west: 5.12, north: 52.09, east: 5.2), rasters: [raster])
        let data = try grid.encoded()
        let back = try HeightGrid(data: data)
        #expect(back == grid)
        let place = Coordinate(latitude: 52.07, longitude: 5.15)
        #expect(abs((back.height(at: place) ?? 0) - (raster.height(at: place) ?? 0)) < 1)
        #expect(data.count < grid.rows * grid.columns * 2, "smaller than the samples")
        #expect(throws: HeightGrid.ReadError.notHeightGrid) { try HeightGrid(data: Data("not a grid at all, no".utf8)) }
        var huge = data
        huge.replaceSubrange(6..<14, with: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF])
        #expect(throws: HeightGrid.ReadError.corrupt) { try HeightGrid(data: huge) }
        var later = data
        later[4] = 9
        #expect(throws: HeightGrid.ReadError.unknownVersion(9)) { try HeightGrid(data: later) }
    }

    @Test("Heights above what a grid holds are kept at its highest")
    func highest() {
        #expect(HeightGrid.stored(20_000) == Int16.max)
        #expect(HeightGrid.stored(-20_000) == Int16.min)
        #expect(HeightGrid.stored(8848.86) == 17698)
    }

    @Test("Several grids as one: the height from the one that covers the place")
    func grids() {
        let a = HeightGrid(north: 1, west: 0, latitudeStep: 1, longitudeStep: 1, rows: 2, columns: 2, halfMetres: [20, 20, 20, 20])
        let b = HeightGrid(north: 1, west: 1, latitudeStep: 1, longitudeStep: 1, rows: 2, columns: 2, halfMetres: [40, 40, 40, 40])
        let both = HeightGrids([a, b])
        #expect(both.height(at: Coordinate(latitude: 0.5, longitude: 0.5)) == 10)
        #expect(both.height(at: Coordinate(latitude: 0.5, longitude: 1.5)) == 20)
        #expect(both.height(at: Coordinate(latitude: 5, longitude: 5)) == nil)
    }

    @Test("A reduced grid has the mean heights round every fourth sample and nearly the same box; HeightGrids gives the grids in a box")
    func reduced() throws {
        let raster = ElevationRaster(
            north: 61, west: 10, latitudeStep: 0.01, longitudeStep: 0.01, rows: 41, columns: 41,
            heights: (0..<(41 * 41)).map { Float($0 % 41) })
        let grid = HeightGrid.make(box: BoundingBox(south: 60.6, west: 10, north: 61, east: 10.4), rasters: [raster])
        let small = grid.reduced(by: 4)
        #expect(small.rows == (grid.rows - 1) / 4 + 1 && small.columns == (grid.columns - 1) / 4 + 1)
        #expect(small.latitudeStep == grid.latitudeStep * 4)
        #expect(abs(small.box.north - grid.box.north) < 1e-9 && abs(small.box.south - grid.box.south) <= grid.latitudeStep * 4)
        let place = Coordinate(latitude: 60.8, longitude: 10.2)
        #expect(abs((small.height(at: place) ?? 0) - (grid.height(at: place) ?? 0)) < 0.6)
        #expect(grid.reduced(by: 1) == grid)

        let grids = HeightGrids([grid])
        #expect(grids.grids(covering: BoundingBox(south: 60.7, west: 10.1, north: 60.8, east: 10.2), reduction: 1) == [grid])
        #expect(grids.grids(covering: BoundingBox(south: 60.7, west: 10.1, north: 60.8, east: 10.2), reduction: 4) == [small])
        #expect(grids.grids(covering: BoundingBox(south: 50, west: 10, north: 51, east: 11), reduction: 1).isEmpty)
    }
}
