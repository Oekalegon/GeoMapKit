import CoreGraphics
import Foundation
import GeoCore
import MapRender
import MapStyle
import Testing

@testable import MapUI

/// What drawing on a map needs (IOS-161): the coordinate of a tap, and overlays drawn with every frame.
@Suite("Drawing on the map")
struct MapEditingTests {
    private let viewport = MapViewport(center: Coordinate(latitude: 60, longitude: 10), zoom: 12, width: 800, height: 600)

    /// A marker at each coordinate, as a line's points being edited are drawn.
    private struct Markers: MapOverlay {
        let overlayID = UUID()
        let coordinates: [Coordinate]

        func items(for viewport: MapViewport) -> [OverlayItem] {
            coordinates.map { .marker(OverlayMarker(center: viewport.screenPoint(for: $0), radius: 4, fill: MapColor(red: 1, green: 0, blue: 0))) }
        }
    }

    @Test("A tap gives the coordinate under it: the middle of the view is its centre")
    func tapped() {
        let middle = MapView.coordinate(at: CGPoint(x: 400, y: 300), in: viewport)
        #expect(abs(middle.latitude - 60) < 1e-9 && abs(middle.longitude - 10) < 1e-9)
        let place = Coordinate(latitude: 60.01, longitude: 10.02)
        let point = viewport.screenPoint(for: place)
        let back = MapView.coordinate(at: CGPoint(x: point.x, y: point.y), in: viewport)
        #expect(abs(back.latitude - place.latitude) < 1e-9 && abs(back.longitude - place.longitude) < 1e-9)
    }

    @Test("On a turned map a tap gives the coordinate drawn under it")
    func turned() {
        let turned = MapViewport(center: Coordinate(latitude: 60, longitude: 10), zoom: 12, width: 800, height: 600, bearing: 90)
        let place = Coordinate(latitude: 60.005, longitude: 10.01)
        let point = turned.screenPoint(for: place)
        let back = MapView.coordinate(at: CGPoint(x: point.x, y: point.y), in: turned)
        #expect(abs(back.latitude - place.latitude) < 1e-9 && abs(back.longitude - place.longitude) < 1e-9)
        // East is up when the top of the view faces east.
        #expect(point.y < 300)
    }

    @Test("A tap across the antimeridian gives a longitude within -180...180")
    func wrapped() {
        let east = MapViewport(center: Coordinate(latitude: 0, longitude: 179.99), zoom: 12, width: 800, height: 600)
        let tapped = MapView.coordinate(at: CGPoint(x: 800, y: 300), in: east)
        #expect(tapped.longitude < -179 && tapped.longitude >= -180)
    }

    @Test("Live overlays give their items for the viewport of the moment, in their order")
    func liveItems() {
        let first = Markers(coordinates: [Coordinate(latitude: 60, longitude: 10)])
        let second = Markers(coordinates: [Coordinate(latitude: 60.001, longitude: 10), Coordinate(latitude: 60.002, longitude: 10)])
        let items = MapLiveOverlays([first, second]).items(for: viewport)
        #expect(items.count == 3)
        guard case .marker(let marker) = items[0] else {
            Issue.record("not a marker")
            return
        }
        #expect(abs(marker.center.x - 400) < 1e-6 && abs(marker.center.y - 300) < 1e-6)
        let moved = MapViewport(center: Coordinate(latitude: 60.001, longitude: 10), zoom: 12, width: 800, height: 600)
        guard case .marker(let after) = MapLiveOverlays([first]).items(for: moved).first else {
            Issue.record("not a marker")
            return
        }
        #expect(after.center.y > 300, "the marker follows the map as it moves")
        #expect(MapLiveOverlays.none.items(for: viewport).isEmpty)
    }

    @Test("The renderer draws overlay items alone, as the live layer has it do")
    func drawsAlone() throws {
        let context = try #require(CGContext(
            data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let marker = OverlayMarker(center: ScreenPoint(x: 10, y: 10), radius: 5, fill: MapColor(red: 1, green: 0, blue: 0))
        CoreGraphicsRenderer().drawOverlays([.marker(marker)], in: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let middle = (10 * context.bytesPerRow) + 10 * 4
        #expect(pixels[middle] == 255 && pixels[middle + 1] == 0 && pixels[middle + 3] == 255)
        #expect(pixels[3] == 0, "nothing outside the marker")
    }
}
