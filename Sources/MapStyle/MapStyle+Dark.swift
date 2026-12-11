extension MapStyle {
    /// A dark map, for the evening and a dark screen: ``standard`` with every colour's lightness turned over, so the land is
    /// dark grey, the water deep blue, and the labels and their halos swap places. Hues stay, a little less saturated.
    ///
    /// Lightness runs from 0.07 to 0.80 instead of the whole range: a black background gives no depth, and white text
    /// that bright is glaring on a dark screen.
    public static let dark = standard.recoloured(name: "Dark") { colour in
        let hsl = colour.hsl
        return MapColor(
            hue: hsl.hue, saturation: hsl.saturation * 0.75, lightness: 0.07 + 0.73 * (1 - hsl.lightness), alpha: hsl.alpha)
    }
}
