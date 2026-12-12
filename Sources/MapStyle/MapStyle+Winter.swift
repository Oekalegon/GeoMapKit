extension MapStyle {
    /// A winter map: ``standard`` under snow. Land and buildings turn pale and cool, vegetation fades towards grey,
    /// and water keeps its blue so the shapes of lakes and coasts stay clear against the white.
    ///
    /// Light, muted colours (the ground) move towards a bluish white; vivid ones (paths and tracks) keep most of their colour and
    /// lightness, and dark ones (lines, labels) only lose saturation, so the marks on the snow keep their contrast.
    // `try!`: a failure to recolour the built-in style is a bug in this package, which the tests would show.
    public static let winter = try! standard.recoloured(name: "Winter") { colour in
        let hsl = colour.hsl
        let isWater = hsl.saturation > 0.2 && (170...250).contains(hsl.hue)
        // Vivid colours are the marks on the snow (roads, paths, route lines): they keep most of their colour and all
        // of their lightness, or a yellow road would melt into the white land around it.
        let isVivid = hsl.saturation >= 0.6 && !isWater
        let saturation = isWater ? hsl.saturation * 0.85 : (isVivid ? hsl.saturation * 0.7 : hsl.saturation * 0.3)
        if isVivid { return MapColor(hue: hsl.hue, saturation: saturation, lightness: hsl.lightness, alpha: hsl.alpha) }
        if hsl.lightness > 0.7 {
            // Snow: nearer white, tinted blue; water stays a little darker than the snow around it.
            let lightness = isWater ? hsl.lightness + (1 - hsl.lightness) * 0.25 : hsl.lightness + (1 - hsl.lightness) * 0.6
            return MapColor(hue: isWater ? hsl.hue : 215, saturation: isWater ? saturation : max(saturation, 0.25), lightness: lightness, alpha: hsl.alpha)
        }
        // Dark marks keep their hue (a brown path stays brownish), with a muted saturation; greys stay grey.
        return MapColor(hue: hsl.hue, saturation: isWater ? saturation : hsl.saturation * 0.6, lightness: hsl.lightness, alpha: hsl.alpha)
    }
    .settingMajorRoads(fill: 0xC6C0B6, casing: 0x7C756A, trunkFill: 0xB1A79F, trunkCasing: 0x6C635A)
    .settingTerrain(hillShade: .standard, contours: .standard)
}
