extension HillShadeStyle: Codable {
    private enum Keys: String, CodingKey, CaseIterable { case shadow, highlight, opacity, exaggeration, azimuth, altitude, visibleZoom, layer }

    public init(from decoder: Decoder) throws {
        try decoder.requireKnownKeys(Keys.self)
        let c = try decoder.container(keyedBy: Keys.self)
        let zooms = try c.decodeIfPresent([Double].self, forKey: .visibleZoom) ?? [9, 17]
        guard zooms.count == 2, zooms[0] <= zooms[1] else {
            throw DecodingError.dataCorruptedError(forKey: .visibleZoom, in: c, debugDescription: "visibleZoom must be [from, to]")
        }
        self.init(
            shadow: try c.decode(MapColor.self, forKey: .shadow), highlight: try c.decode(MapColor.self, forKey: .highlight),
            opacity: try c.decode(ZoomValue<Double>.self, forKey: .opacity),
            exaggeration: try c.decodeIfPresent(ZoomValue<Double>.self, forKey: .exaggeration) ?? ZoomValue(constant: 1),
            azimuth: try c.decodeIfPresent(Double.self, forKey: .azimuth) ?? 315,
            altitude: try c.decodeIfPresent(Double.self, forKey: .altitude) ?? 45,
            visibleZoom: zooms[0]...zooms[1], layer: try c.decodeIfPresent(Int.self, forKey: .layer) ?? 13)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(shadow, forKey: .shadow)
        try c.encode(highlight, forKey: .highlight)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(exaggeration, forKey: .exaggeration)
        try c.encode(azimuth, forKey: .azimuth)
        try c.encode(altitude, forKey: .altitude)
        try c.encode([visibleZoom.lowerBound, visibleZoom.upperBound], forKey: .visibleZoom)
        try c.encode(layer, forKey: .layer)
    }
}
