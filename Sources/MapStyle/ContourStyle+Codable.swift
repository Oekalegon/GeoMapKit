extension ContourStyle: Codable {
    private enum Keys: String, CodingKey, CaseIterable { case color, width, indexWidth, intervals, indexEvery, label, visibleZoom, layer }

    public init(from decoder: Decoder) throws {
        try decoder.requireKnownKeys(Keys.self)
        let c = try decoder.container(keyedBy: Keys.self)
        let zooms = try c.decodeIfPresent([Double].self, forKey: .visibleZoom) ?? [11, 24]
        guard zooms.count == 2, zooms[0] <= zooms[1] else {
            throw DecodingError.dataCorruptedError(forKey: .visibleZoom, in: c, debugDescription: "visibleZoom must be [from, to]")
        }
        let intervals = try c.decode([ContourInterval].self, forKey: .intervals)
        guard !intervals.isEmpty, intervals.allSatisfy({ $0.metres > 0 && $0.metres.isFinite }) else {
            throw DecodingError.dataCorruptedError(forKey: .intervals, in: c, debugDescription: "intervals must be positive metres")
        }
        self.init(
            color: try c.decode(MapColor.self, forKey: .color), width: try c.decode(ZoomValue<Double>.self, forKey: .width),
            indexWidth: try c.decode(ZoomValue<Double>.self, forKey: .indexWidth), intervals: intervals,
            indexEvery: try c.decodeIfPresent(Int.self, forKey: .indexEvery) ?? 5,
            label: try c.decodeIfPresent(LabelStyle.self, forKey: .label), visibleZoom: zooms[0]...zooms[1],
            layer: try c.decodeIfPresent(Int.self, forKey: .layer) ?? 13)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(color, forKey: .color)
        try c.encode(width, forKey: .width)
        try c.encode(indexWidth, forKey: .indexWidth)
        try c.encode(intervals, forKey: .intervals)
        try c.encode(indexEvery, forKey: .indexEvery)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encode([visibleZoom.lowerBound, visibleZoom.upperBound], forKey: .visibleZoom)
        try c.encode(layer, forKey: .layer)
    }
}
