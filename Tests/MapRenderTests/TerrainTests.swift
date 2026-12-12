import CoreGraphics
import Elevation
import FeatureStore
import Foundation
import GeoCore
import ImageIO
import MapStyle
import Testing

@testable import MapRender

@Suite("Hill shade and contour lines (IOS-165)")
struct TerrainTests {
    private let centre = Coordinate(latitude: 60.5, longitude: 10.5)

    /// Heights round the centre from a function of the offset from it in metres (east, north).
    private func heights(_ height: @escaping (Double, Double) -> Double) -> HeightGrids {
        let step = 1.0 / 3600, rows = 1_200, columns = 1_200
        let north = centre.latitude + Double(rows / 2) * step, west = centre.longitude - Double(columns / 2) * step * 2
        let metresPerLongitude = 111_320 * cos(centre.latitude * .pi / 180)
        var values = [Float](repeating: 0, count: rows * columns)
        for row in 0..<rows {
            for column in 0..<columns {
                let latitude = north - Double(row) * step, longitude = west + Double(column) * step * 2
                values[row * columns + column] = Float(
                    height((longitude - centre.longitude) * metresPerLongitude, (latitude - centre.latitude) * 111_320))
            }
        }
        let raster = ElevationRaster(
            north: north, west: west, latitudeStep: step, longitudeStep: step * 2, rows: rows, columns: columns, heights: values)
        let box = BoundingBox(south: north - Double(rows - 1) * step, west: west, north: north, east: west + Double(columns - 1) * step * 2)
        return HeightGrids([HeightGrid.make(box: box, rasters: [raster])])
    }

    private func viewport(zoom: Double = 14, bearing: Double = 0) -> MapViewport {
        MapViewport(center: centre, zoom: zoom, width: 200, height: 160, bearing: bearing)
    }

    // MARK: Shade

    @Test("A slope turned away from the light (top left) is shaded dark, one turned to it light, flat land not at all")
    func shade() throws {
        // Rising to the east: the slope faces west, towards the light; falling to the east faces away.
        let towards = try #require(TerrainBuilder.terrain(for: viewport(), heights: heights { east, _ in 500 + east * 0.3 }, style: .standard)?.shade)
        let away = try #require(TerrainBuilder.terrain(for: viewport(), heights: heights { east, _ in 500 - east * 0.3 }, style: .standard)?.shade)
        let middle = ScreenPoint(x: 100, y: 80)
        #expect(away.opacity(at: middle) > towards.opacity(at: middle) * 1.2)
        let dark = (away.columns * (away.rows / 2) + away.columns / 2) * 4
        #expect(away.pixels[dark] < 60, "the shadow colour is dark")
        let light = (towards.columns * (towards.rows / 2) + towards.columns / 2) * 4
        #expect(towards.pixels[light] > towards.pixels[light + 3] / 2, "the highlight is light")
        let flat = TerrainBuilder.terrain(for: viewport(), heights: heights { _, _ in 300 }, style: .standard)
        #expect(flat?.shade == nil)
    }

    @Test("A turned map keeps its light at the top left of the screen")
    func turned() throws {
        let slope = heights { east, _ in 500 - east * 0.3 }
        let north = try #require(TerrainBuilder.terrain(for: viewport(), heights: slope, style: .standard)?.shade)
        // Turned half round, the slope that faced east now faces the left of the screen, towards the light.
        let south = try #require(TerrainBuilder.terrain(for: viewport(bearing: 180), heights: slope, style: .standard)?.shade)
        let middle = ScreenPoint(x: 100, y: 80)
        #expect(north.opacity(at: middle) > south.opacity(at: middle))
        #expect(north.pixels[(north.columns * 40 + 50) * 4] < south.pixels[(south.columns * 40 + 50) * 4])
    }

    @Test("No shade outside its zooms, without heights, or when it's turned off; none where the heights end")
    func none() {
        let slope = heights { east, _ in 500 - east * 0.3 }
        #expect(TerrainBuilder.terrain(for: viewport(zoom: 8), heights: slope, style: .standard) == nil)
        #expect(TerrainBuilder.terrain(for: viewport(zoom: 14), heights: slope, style: .watch) == nil)
        #expect(TerrainBuilder.terrain(for: viewport(zoom: 14), heights: slope, style: .standard, hillShade: false, contours: false) == nil)
        #expect(TerrainBuilder.terrain(for: viewport(zoom: 14), heights: slope, style: .standard, hillShade: false)?.shade == nil)
        let elsewhere = MapViewport(center: Coordinate(latitude: 40, longitude: 3), zoom: 14, width: 200, height: 160)
        #expect(TerrainBuilder.terrain(for: elsewhere, heights: slope, style: .standard) == nil)
    }

    @Test("Zoomed out the grids are asked for reduced, so a whole region doesn't fill the memory")
    func reduction() {
        #expect(TerrainSamples.reduction(metresPerSample: 10) == 1)
        #expect(TerrainSamples.reduction(metresPerSample: 120) == 2)
        #expect(TerrainSamples.reduction(metresPerSample: 380) == 4)
        #expect(TerrainSamples.reduction(metresPerSample: 100_000) == 32)
    }

    // MARK: Contour lines

    @Test("A round hill gives closed rings at every interval, every fifth an index line, none at sea level")
    func hill() throws {
        // A cone 160 m high and 320 m across at the foot, on land at 5 m: wholly in the view.
        let cone = heights { east, north in max(5, 165 - (east * east + north * north).squareRoot()) }
        let contours = try #require(TerrainBuilder.terrain(for: viewport(zoom: 15), heights: cone, style: .standard)?.contours)
        let levels = Set(contours.map(\.height))
        #expect(levels == Set(stride(from: 10.0, through: 160, by: 10)))
        #expect(contours.allSatisfy { $0.points.first == $0.points.last }, "every ring is closed")
        #expect(contours.filter(\.isIndex).map(\.height).sorted() == [50, 100, 150])
        #expect(contours.count == levels.count, "one ring each")
        // The 100 m ring is round: 65 m from the top.
        let ring = try #require(contours.first { $0.height == 100 })
        let metresPerPoint = viewport(zoom: 15).metresPerPoint
        let radii = ring.points.map { (($0.x - 100) * ($0.x - 100) + ($0.y - 80) * ($0.y - 80)).squareRoot() * metresPerPoint }
        #expect(radii.allSatisfy { abs($0 - 65) < 8 })
    }

    @Test("The interval follows the zoom, and there are no lines below zoom 11")
    func intervals() throws {
        let style = try #require(MapStyle.standard.contours)
        #expect(style.interval(atZoom: 10.9) == nil)
        #expect(style.interval(atZoom: 11) == 100)
        #expect(style.interval(atZoom: 12.5) == 50)
        #expect(style.interval(atZoom: 14) == 20)
        #expect(style.interval(atZoom: 18) == 10)
        #expect(style.isIndex(500, interval: 100) && style.isIndex(100, interval: 20) && !style.isIndex(60, interval: 20))
    }

    @Test("A saddle and a ridge join into lines that end at the edge of the view")
    func open() throws {
        // A ridge running north to south: each line runs the whole height of the view, one on each side.
        let ridge = heights { east, _ in 200 - abs(east) * 0.5 }
        let contours = try #require(TerrainBuilder.terrain(for: viewport(zoom: 15), heights: ridge, style: .standard)?.contours)
        let at150 = contours.filter { $0.height == 150 }
        #expect(at150.count == 2)
        for line in at150 {
            let ys = line.points.map(\.y)
            #expect((ys.min() ?? 0) < 0 && (ys.max() ?? 0) > 160, "from above the view to below it")
        }
    }

    @Test("Smoothing keeps the ends of an open line and closes a closed one")
    func smoothing() {
        let open = [ScreenPoint(x: 0, y: 0), ScreenPoint(x: 10, y: 0), ScreenPoint(x: 10, y: 10)]
        let smoothed = ContourTracer.smoothed(open)
        #expect(smoothed.first == open.first && smoothed.last == open.last && smoothed.count == 6)
        let closed = open + [open[0]]
        let round = ContourTracer.smoothed(closed)
        #expect(round.first == round.last)
    }

    // MARK: Drawing

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &buffer, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return buffer
    }

    @Test("The shade and lines are drawn over the land fills and under the water, with heights along the index lines")
    func drawn() throws {
        let cone = heights { east, north in max(5, 165 - (east * east + north * north).squareRoot()) }
        let view = viewport(zoom: 15)
        var scene = MapScene(viewport: view, band: .detail, steps: [], cellCount: 1)
        let flat = try CoreGraphicsRenderer().cgImage(for: scene, style: .standard, scale: 1)
        scene.terrain = TerrainBuilder.terrain(for: view, heights: cone, style: .standard)
        // A lake over the bottom right quarter.
        let lake = [ScreenPoint(x: 100, y: 80), ScreenPoint(x: 200, y: 80), ScreenPoint(x: 200, y: 160), ScreenPoint(x: 100, y: 160), ScreenPoint(x: 100, y: 80)]
        scene.steps = [SceneStep(step: DrawStep(featureClass: .waterArea, part: .body), areas: [SceneArea(featureClass: .waterArea, objectID: 1, rings: [lake], outline: [])])]
        let shaded = try pixels(CoreGraphicsRenderer().cgImage(for: scene, style: .standard, scale: 1))
        let plain = try pixels(flat)
        func brightness(_ buffer: [UInt8], _ x: Int, _ y: Int) -> Int { Int(buffer[(y * 200 + x) * 4]) + Int(buffer[(y * 200 + x) * 4 + 1]) }
        // The slope of the cone that faces the bottom right is in shadow, left of the lake.
        #expect(brightness(shaded, 95, 85) < brightness(plain, 95, 85) - 20)
        // The lake covers what is under it.
        let water = MapColor(hex: 0xAAD3EA)
        #expect(abs(Int(shaded[(120 * 200 + 150) * 4]) - Int((water.red * 255).rounded())) <= 2)
        let labels = LabelCandidates.contourLabels(of: scene, style: .standard)
        #expect(Set(labels.map(\.text)) == ["50", "100", "150"])
        #expect(labels.allSatisfy { $0.style.priority < 0 && $0.objectID < 0 })
        #expect(LabelCandidates.contourLabels(of: MapScene(viewport: viewport(zoom: 13.5), band: .detail, steps: [], cellCount: 1), style: .standard).isEmpty)
    }

    @Test("The styles: standard and winter strong, dark weaker with a dark shadow, the Watch none; all read back from JSON")
    func styles() throws {
        #expect(MapStyle.standard.hillShade == .standard && MapStyle.winter.hillShade == .standard)
        #expect(MapStyle.dark.hillShade == .dark && MapStyle.dark.contours == .dark)
        #expect(MapStyle.watch.hillShade == nil && MapStyle.watch.contours == nil)
        #expect((MapStyle.dark.hillShade?.shadow.red ?? 1) < 0.1)
        for style in [MapStyle.standard, .dark] {
            let read = try MapStyle(json: style.jsonData())
            #expect(read.hillShade == style.hillShade)
            #expect(read.contours == style.contours)
        }
    }
}

@Suite("Hill shade on real heights (IOS-165)")
struct RealTerrainTests {
    /// Writes pictures of the shade and lines over Mjøsa (Norway) at a few zooms, from the Copernicus file of N60 E010 named by
    /// `GEOMAPKIT_COPERNICUS_N60E010`, into the folder named by `GEOMAPKIT_TERRAIN_PICTURES`, for looking at; skipped without them.
    @Test("Pictures of real land", .enabled(if: ProcessInfo.processInfo.environment["GEOMAPKIT_TERRAIN_PICTURES"] != nil))
    func pictures() throws {
        let environment = ProcessInfo.processInfo.environment
        let file = try #require(environment["GEOMAPKIT_COPERNICUS_N60E010"])
        let folder = URL(fileURLWithPath: try #require(environment["GEOMAPKIT_TERRAIN_PICTURES"]))
        let raster = try GeoTIFFElevationReader.read(contentsOf: URL(fileURLWithPath: file))
        let grid = HeightGrid.make(box: BoundingBox(south: 60.55, west: 10.2, north: 60.95, east: 10.8), rasters: [raster])
        let start = Date()
        for (zoom, style) in [(10.5, MapStyle.standard), (12.5, .standard), (14.5, .standard), (14.5, .dark), (16, .standard)] {
            let view = MapViewport(center: Coordinate(latitude: 60.75, longitude: 10.5), zoom: zoom, width: 600, height: 450)
            var scene = MapScene(viewport: view, band: .detail, steps: [], cellCount: 0)
            scene.terrain = TerrainBuilder.terrain(for: view, heights: HeightGrids([grid]), style: style)
            let png = try CoreGraphicsRenderer().pngData(for: scene, style: style, scale: 2)
            try png.write(to: folder.appending(path: "terrain-\(style.name)-\(zoom).png"))
        }
        print("five pictures in \(Date().timeIntervalSince(start)) s")
    }
}
