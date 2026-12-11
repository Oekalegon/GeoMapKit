import FeatureStore
import Testing

@testable import MapStyle

@Suite("Recoloured styles")
struct MapStyleRecolourTests {
    @Test func identityKeepsTheStyleButItsName() {
        let copy = MapStyle.standard.recoloured(name: "Copy") { $0 }
        var expected = MapStyle.standard
        expected.name = "Copy"
        #expect(copy == expected)
    }

    @Test func everyColourIsPassedThrough() {
        let style = MapStyle.standard.recoloured(name: "Red") { MapColor(red: 1, green: 0, blue: 0, alpha: $0.alpha) }
        #expect(style.background == MapColor(hex: 0xFF0000))
        #expect(style.style(for: .sea)?.fill?.color.value(atZoom: 10) == MapColor(hex: 0xFF0000))
        // The tint of military land is translucent, and stays so.
        let tint = style.style(for: .militaryArea)?.fill?.color.value(atZoom: 10)
        #expect(tint?.alpha ?? 1 < 0.2)
    }

    @Test func geometryAndOrderStayTheSame() {
        for style in [MapStyle.dark, MapStyle.winter] {
            #expect(style.classes.keys == MapStyle.standard.classes.keys)
            #expect(style.visibleClasses(atZoom: 14) == MapStyle.standard.visibleClasses(atZoom: 14))
            #expect(style.labels == MapStyle.standard.labels && style.attribution == MapStyle.standard.attribution)
            #expect(style.style(for: .roadMajor)?.layer == MapStyle.standard.style(for: .roadMajor)?.layer)
        }
    }

    @Test func darkIsDarkerThanStandardAndItsLabelsLighter() throws {
        #expect(MapStyle.dark.name == "Dark")
        #expect(MapStyle.dark.background.hsl.lightness < 0.2)
        let land = try #require(MapStyle.dark.style(for: .landcover)?.fill?.color.value(atZoom: 12))
        #expect(land.hsl.lightness < 0.3)
        let label = try #require(MapStyle.dark.style(for: .waterArea)?.label?.color)
        let standardLabel = try #require(MapStyle.standard.style(for: .waterArea)?.label?.color)
        #expect(label.hsl.lightness > standardLabel.hsl.lightness)
    }

    @Test func winterIsPaleOnLandAndBlueOnWater() throws {
        #expect(MapStyle.winter.name == "Winter")
        #expect(MapStyle.winter.background.hsl.lightness > 0.9)
        let forest = try #require(MapStyle.winter.style(for: .forest)?.fill?.color.value(atZoom: 12))
        #expect(forest.hsl.lightness > 0.8 && forest.hsl.saturation < 0.5)
        let sea = try #require(MapStyle.winter.style(for: .sea)?.fill?.color.value(atZoom: 12))
        #expect((190...240).contains(sea.hsl.hue) && sea.hsl.saturation > 0.3)
    }

    @Test(arguments: [MapStyle.dark, MapStyle.winter])
    func newStylesSurviveARoundTrip(style: MapStyle) throws {
        #expect(try MapStyle(json: style.jsonData()) == style)
    }

    @Test func hueRoundTripsThroughHSL() {
        for hex: UInt32 in [0xAAD3EA, 0xC5DDB0, 0xF2EFE9, 0xD03030, 0x808080] {
            let colour = MapColor(hex: hex)
            let hsl = colour.hsl
            let back = MapColor(hue: hsl.hue, saturation: hsl.saturation, lightness: hsl.lightness)
            #expect(abs(back.red - colour.red) < 1e-9 && abs(back.green - colour.green) < 1e-9 && abs(back.blue - colour.blue) < 1e-9)
        }
    }
}
