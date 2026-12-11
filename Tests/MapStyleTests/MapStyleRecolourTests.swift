import FeatureStore
import Testing

@testable import MapStyle

@Suite("Recoloured styles")
struct MapStyleRecolourTests {
    @Test func identityKeepsTheStyleButItsName() throws {
        let copy = try MapStyle.standard.recoloured(name: "Copy") { $0 }
        var expected = MapStyle.standard
        expected.name = "Copy"
        #expect(copy == expected)
    }

    @Test func everyColourIsPassedThrough() throws {
        let style = try MapStyle.standard.recoloured(name: "Red") { MapColor(red: 1, green: 0, blue: 0, alpha: $0.alpha) }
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

    @Test func nestedColoursAreRecolouredToo() throws {
        let style = try MapStyle.standard.recoloured(name: "Red") { MapColor(red: 1, green: 0, blue: 0, alpha: $0.alpha) }
        let text = String(decoding: try style.jsonData(), as: UTF8.self)
        // Labels, halos, casings, bridges, tunnels and variants are all in the document: every colour in it is red.
        let colours = text.matches(of: /"#([0-9A-Fa-f]{6})(?:[0-9A-Fa-f]{2})?"/).map { String($0.output.1).uppercased() }
        #expect(colours.count > 100)
        #expect(colours.allSatisfy { $0 == "FF0000" })
    }

    @Test(arguments: [MapStyle.dark, MapStyle.winter])
    func newStylesDifferFromStandard(style: MapStyle) {
        #expect(style != MapStyle.standard && style.name != MapStyle.standard.name)
        #expect(style.background != MapStyle.standard.background)
    }

    /// The marks on the map must stay readable on the ground, whatever the colours.
    @Test(arguments: [MapStyle.dark, MapStyle.winter])
    func roadsStandOutFromTheLand(style: MapStyle) throws {
        let road = try #require(style.style(for: .roadMajor)?.stroke?.color.value(atZoom: 14))
        let land = try #require(style.style(for: .landcover)?.fill?.color.value(atZoom: 14))
        #expect(abs(road.hsl.lightness - land.hsl.lightness) > 0.12)
    }

    @Test func majorRoadsAreSetByHandIncludingTheTrunkVariant() throws {
        let road = try #require(MapStyle.dark.style(for: .roadMajor))
        #expect(road.stroke?.color.value(atZoom: 14) == MapColor(hex: 0x9E8961))
        #expect(road.stroke?.casing?.color.value(atZoom: 14) == MapColor(hex: 0x645A4A))
        let trunk = try #require(MapStyle.winter.style(for: .roadMajor, variant: 0))
        #expect(trunk.stroke?.color.value(atZoom: 14) == MapColor(hex: 0xB1A79F))
        #expect(trunk.stroke?.casing?.color.value(atZoom: 14) == MapColor(hex: 0x6C635A))
    }

    /// Roads are nearly grey in every style, which is what the muted look is.
    @Test(arguments: [MapStyle.standard, MapStyle.dark, MapStyle.winter])
    func majorRoadsAreMuted(style: MapStyle) throws {
        let road = try #require(style.style(for: .roadMajor)?.stroke?.color.value(atZoom: 14))
        #expect(road.hsl.saturation < 0.35)
    }
}
