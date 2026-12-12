import Foundation

extension MapStyle {
    /// A copy of the style with every colour passed through `transform`, under another name.
    ///
    /// Backgrounds, fills, strokes and their casings, labels and their halos, points, variants, bridges and tunnels
    /// are all recoloured, since the style is written to its JSON form and every quoted `"#RRGGBB"` or `"#RRGGBBAA"`
    /// in the document is replaced. That includes a text that only looks like a colour (a style name or a tag value
    /// of `"#ABCDEF"`), which no built-in style has. Widths, zoom ranges and layers stay as they are, so the result draws
    /// the same features in the same order, only in other colours. The built-in ``dark`` and ``winter`` styles are made
    /// this way from ``standard``.
    ///
    /// - Parameters:
    ///   - name: The new style's name.
    ///   - transform: Maps each colour; its opacity is passed in and may be kept or changed.
    /// - Returns: The recoloured style.
    /// - Throws: ``MapStyleError`` if the style can't be written as JSON and read back, which is a bug in this package.
    public func recoloured(name: String, _ transform: (MapColor) -> MapColor) throws -> MapStyle {
        var text = String(decoding: try jsonData(), as: UTF8.self)
        let colours = try NSRegularExpression(pattern: "\"#[0-9A-Fa-f]{6}(?:[0-9A-Fa-f]{2})?\"")
        let range = NSRange(text.startIndex..., in: text)
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        for match in colours.matches(in: text, range: range).reversed() {
            guard let found = Range(match.range, in: text) else { continue }
            let colour = try decoder.decode(MapColor.self, from: Data(text[found].utf8))
            let replacement = try encoder.encode(transform(colour))
            text.replaceSubrange(found, with: String(decoding: replacement, as: UTF8.self))
        }
        var style = try MapStyle(json: Data(text.utf8))
        style.name = name
        return style
    }
}

extension MapStyle {
    /// A copy with the colours of the major roads and of the motorways and trunk roads (the variant of `roadMajor`) set.
    ///
    /// The roads of ``standard`` are nearly grey, so no rule over a colour's saturation can tell them from the ground; the
    /// styles made from it set their roads by hand instead.
    ///
    /// - Parameters:
    ///   - fill: The line colour of a major road, as a `0xRRGGBB` value.
    ///   - casing: Its outline.
    ///   - trunkFill: The line colour of a motorway or trunk road.
    ///   - trunkCasing: Its outline.
    func settingMajorRoads(fill: UInt32, casing: UInt32, trunkFill: UInt32, trunkCasing: UInt32) -> MapStyle {
        var style = self
        guard var road = style.classes[.roadMajor] else { return self }
        road.stroke?.color = .color(fill)
        road.stroke?.casing?.color = .color(casing)
        for index in road.variants.indices where road.variants[index].stroke != nil {
            road.variants[index].stroke?.color = .color(trunkFill)
            road.variants[index].stroke?.casing?.color = .color(trunkCasing)
        }
        style.classes[.roadMajor] = road
        return style
    }
}

extension MapColor {
    /// The colour as hue (0...360), saturation and lightness (both 0...1), with its opacity.
    var hsl: (hue: Double, saturation: Double, lightness: Double, alpha: Double) {
        let high = max(red, green, blue)
        let low = min(red, green, blue)
        let lightness = (high + low) / 2
        let spread = high - low
        guard spread > 0 else { return (0, 0, lightness, alpha) }
        let saturation = spread / (1 - abs(2 * lightness - 1))
        var hue: Double
        switch high {
        case red: hue = (green - blue) / spread
        case green: hue = (blue - red) / spread + 2
        default: hue = (red - green) / spread + 4
        }
        hue = (hue * 60).truncatingRemainder(dividingBy: 360)
        return (hue < 0 ? hue + 360 : hue, saturation, lightness, alpha)
    }

    /// A colour from hue (degrees), saturation and lightness (0...1) and opacity.
    init(hue: Double, saturation: Double, lightness: Double, alpha: Double = 1) {
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let sector = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let second = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let (red, green, blue): (Double, Double, Double)
        switch Int(sector) {
        case 0: (red, green, blue) = (chroma, second, 0)
        case 1: (red, green, blue) = (second, chroma, 0)
        case 2: (red, green, blue) = (0, chroma, second)
        case 3: (red, green, blue) = (0, second, chroma)
        case 4: (red, green, blue) = (second, 0, chroma)
        default: (red, green, blue) = (chroma, 0, second)
        }
        let match = lightness - chroma / 2
        self.init(red: red + match, green: green + match, blue: blue + match, alpha: alpha)
    }
}

extension MapStyle {
    /// A copy with the hill shade and contour lines set: a recoloured style would turn a dark shadow light.
    func settingTerrain(hillShade: HillShadeStyle?, contours: ContourStyle?) -> MapStyle {
        var style = self
        style.hillShade = hillShade
        style.contours = contours
        return style
    }
}
