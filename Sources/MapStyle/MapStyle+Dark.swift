extension MapStyle {
    /// A dark map, for the evening and a dark screen: ``standard`` with every colour's lightness turned over, so the land is
    /// dark grey, the water deep blue, and the labels and their halos swap places. Hues stay, a little less saturated.
    ///
    /// Lightness runs from 0.07 to 0.80 instead of the whole range: a black background gives no depth, and white text
    /// that bright is glaring on a dark screen. Vivid colours (the blue of water excepted) keep their saturation and are at least 0.45 light:
    /// turned over they would be barely lighter than the land. The major roads are set by hand, as muted grey-browns that
    /// stand out from the land without glowing.
    // `try!`: a failure to recolour the built-in style is a bug in this package, which the tests would show.
    public static let dark = try! standard.recoloured(name: "Dark") { colour in
        let hsl = colour.hsl
        let turned = 0.07 + 0.73 * (1 - hsl.lightness)
        // Blues are the water, which is darker than the land here.
        if hsl.saturation >= 0.6, !(170...250).contains(hsl.hue) {
            return MapColor(hue: hsl.hue, saturation: hsl.saturation, lightness: max(turned, 0.45), alpha: hsl.alpha)
        }
        return MapColor(hue: hsl.hue, saturation: hsl.saturation * 0.75, lightness: turned, alpha: hsl.alpha)
    }
    .settingMajorRoads(fill: 0x9E8961, casing: 0x645A4A, trunkFill: 0xA58B74, trunkCasing: 0x5A4D3F)
    .settingTerrain(hillShade: .dark, contours: .dark)
}
