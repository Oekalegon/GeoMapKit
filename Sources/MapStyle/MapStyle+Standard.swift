extension MapStyle {
    /// The default style for iOS, iPadOS and macOS: every class, light colours, trails drawn on top.
    ///
    /// Roads take their real width from the `lanes` tag when zoomed in (3 m per lane,
    /// two lanes when untagged) and an outline (casing) that thickens as you zoom in; paths and tracks keep a screen width so they stay visible.
    public static let standard = MapStyle(
        name: "Standard", background: MapColor(hex: 0xF2EFE9),
        classes: [
            // The sea, under everything else; the coastline is a fine line on its edge.
            .sea: ClassStyle(fill: FillStyle(color: .color(0xAAD3EA)), layer: 9),
            .coastline: ClassStyle(stroke: .line(0x6FA8C8, ZoomValue((8, 0.5), (16, 1.2))), layer: 14),
            // A road that is an area (a yard, a square): filled like a road, with a thin outline, over the land cover and under the buildings and roads.
            .roadArea: ClassStyle(
                fill: FillStyle(color: .color(0xFFFFFF)), stroke: .line(0xB0B0B0, .constant(0.5)), visibleZoom: 14...24, layer: 13),
            .landuseUrban: ClassStyle(fill: FillStyle(color: .color(0xE6E0D8)), visibleZoom: 9...24, layer: 10),
            // Farmland is a lighter, yellower green than the rest of the land cover (meadows, grass, orchards).
            .landcover: ClassStyle(
                fill: FillStyle(color: .color(0xDDE8C8)), visibleZoom: 10...24, layer: 11,
                variants: [StyleVariant(name: "Farmland", subclasses: ["farmland"], fill: FillStyle(color: .color(0xEBEDC9)))]),
            // Ground that is not vegetation (rule table 18): bare rock, scree and sand in a grey beige, wetland in a bluish green, and
            // glaciers white with a light blue border (on the layer of the forest, above it, because a glacier lies over the land cover).
            .bareGround: ClassStyle(fill: FillStyle(color: .color(0xDEDAD2)), visibleZoom: 10...24, layer: 12),
            // Sand and beaches in a light yellow. Sand, bare ground and wetland are on the layer of the forest (and above it): they lie in
            // woods (inland dunes, rock outcrops, bogs), and a forest polygon that covers them must not hide them.
            .sand: ClassStyle(fill: FillStyle(color: .color(0xF3E9BF)), visibleZoom: 10...24, layer: 12),
            .wetland: ClassStyle(fill: FillStyle(color: .color(0xC4DDD6)), visibleZoom: 10...24, layer: 12),
            .glacier: ClassStyle(
                fill: FillStyle(color: .color(0xFFFFFF)), stroke: .line(0x7FB5DC, ZoomValue((9, 0.8), (16, 1.5))), visibleZoom: 9...24, layer: 12),
            // Military land, an area to keep out of: a dashed red outline and a faint red tint (26 of 255, a value that survives the JSON round trip). The tint is translucent and drawn above the
            // water, so a military area at sea (a radar sector, a firing range) shows the water and the land under it.
            .militaryArea: ClassStyle(
                fill: FillStyle(color: .color(0xD03030, alpha: 26.0 / 255)),
                stroke: .line(0xC02020, ZoomValue((9, 0.8), (16, 1.5)), dash: [6, 3]), visibleZoom: 9...24, layer: 16),
            .forest: ClassStyle(fill: FillStyle(color: .color(0xC5DDB0)), layer: 12),
            // The name of a lake goes in its water; a pond (less than about 1,200 square points on the screen) is not named.
            .waterArea: ClassStyle(
                fill: FillStyle(color: .color(0xAAD3EA)),
                label: LabelStyle(
                    size: ZoomValue((10, 10), (14, 12)), color: MapColor(hex: 0x2F6F9F), priority: 18, visibleZoom: 10...24, minimumArea: 1_200),
                layer: 13),
            // The name of a river that is drawn as an area (the centre line is not drawn there): along its course, like a stream.
            .riverName: ClassStyle(
                label: LabelStyle(size: ZoomValue((10, 10), (14, 12)), color: MapColor(hex: 0x2F6F9F), priority: 21, visibleZoom: 10...24),
                visibleZoom: 9...24, layer: 22),
            // The names of countries on the world overview: from the whole world to zoom 6, the larger first (the subclass is the label rank of
            // Natural Earth, then the population), in grey. A country name goes before a city name that overlaps it
            // (priority above `place`), or a long one such as that of the United States would lose to the cities in the country.
            .countryName: ClassStyle(
                label: LabelStyle(
                    size: ZoomValue((1, 9), (4, 12), (6, 14)), color: MapColor(hex: 0x6B6B6B), haloWidth: 2.5, priority: 55, visibleZoom: 1...6.5,
                    thinningRadius: ZoomValue((1, 80), (4, 45), (6, 0))),
                visibleZoom: 1...6.5, layer: 62),
            // Buildings from zoom 14 as a fill, which shows where a town is built; the outline fades in by zoom 15.
            .building: ClassStyle(
                fill: FillStyle(color: .color(0xD9D0C9)),
                stroke: StrokeStyle(
                    color: ZoomValue((14.5, MapColor(hex: 0xBFB5AB, alpha: 0)), (15, MapColor(hex: 0xBFB5AB))),
                    width: LineWidth(points: .constant(0.5))),
                visibleZoom: 14...24, layer: 14),
            // The names of the two regions a border separates are written small along it, each on the side of its region.
            .boundary: ClassStyle(
                stroke: .line(0x9E7CB1, ZoomValue((8, 0.8), (16, 1.5)), dash: [6, 3]),
                label: LabelStyle(
                    size: ZoomValue((9, 5.5), (14, 6.5)), color: MapColor(hex: 0x7B5A91), haloWidth: 0, priority: 22,
                    visibleZoom: 9...24, placement: .besideLine),
                layer: 20),
            // The border of a national park or a nature reserve: dark green on land, dark blue in the sea.
            .parkBorder: ClassStyle(
                stroke: .line(0x2E6B34, ZoomValue((8, 0.8), (16, 1.5)), dash: [6, 3]), layer: 20),
            .parkBorderSea: ClassStyle(
                stroke: .line(0x2A5C9A, ZoomValue((8, 0.8), (16, 1.5)), dash: [6, 3]), layer: 20),
            // The outline of a lake, a fjord or a wide river, in the colour of the coastline; the stretches on a coast are left
            // out when the file is built, so that no line runs across a river mouth.
            .waterEdge: ClassStyle(stroke: .line(0x6FA8C8, ZoomValue((8, 0.5), (16, 1.2))), layer: 14),
            // Piers and breakwaters: white like the streets, with a fine grey casing; a filled area is white too.
            .pier: ClassStyle(
                fill: FillStyle(color: .color(0xFFFFFF)),
                stroke: StrokeStyle(
                    color: .color(0xFFFFFF), width: LineWidth(points: ZoomValue((14, 0.8), (18, 3))),
                    casing: .init(color: .color(0xBBBBBB), extraPoints: ZoomValue((14, 0), (15, 0.3), (18, 0.8)))),
                visibleZoom: 14...24, layer: 15),
            // A national border: the boundary line on a wide, solid, transparent band of the same colour.
            .countryBorder: ClassStyle(
                stroke: StrokeStyle(
                    color: .color(0x9E7CB1), width: LineWidth(points: ZoomValue((8, 0.8), (16, 1.5))), dash: [6, 3],
                    casing: .init(color: ZoomValue(constant: MapColor(hex: 0x9E7CB1, alpha: 115.0 / 255)), extraPoints: ZoomValue((8, 2), (12, 3), (16, 6)))),
                label: LabelStyle(
                    size: ZoomValue((6, 5.5), (10, 6.5), (14, 7.5)), color: MapColor(hex: 0x7B5A91), haloWidth: 0, priority: 24,
                    visibleZoom: 6...24, placement: .besideLine),
                layer: 20),
            .waterLine: ClassStyle(
                stroke: .line(0x6FB3DB, ZoomValue((8, 0.6), (12, 1.2), (17, 3))),
                label: LabelStyle(size: .constant(10), color: MapColor(hex: 0x2F6F9F), priority: 20, visibleZoom: 11...24), layer: 21,
                tunnel: TunnelStyle(opacity: 0.6, dash: [3, 2])),
            .railway: ClassStyle(
                stroke: .line(0x777777, ZoomValue((8, 0.6), (14, 1.4))), layer: 22,
                bridge: BridgeStyle(casing: .init(color: .color(0x4F4F4F), extraPoints: ZoomValue((10, 0.4), (16, 1.2)))),
                tunnel: TunnelStyle(opacity: 0.4, dash: [2, 3])),
            // Power lines, and the towers, poles and portals along them (nodes, from zoom 15). Cables under the ground or the sea are not drawn
            // (`location` is only in the detail band until a rebuild with rule table 21 kept tags, so below zoom 15 they still show).
            .powerLine: ClassStyle(
                stroke: .line(0x9A9A9A, .constant(0.6)),
                point: PointStyle(radius: ZoomValue((14, 1.2), (17, 2.4)), color: .color(0x6F6F6F), outlineWidth: 0),
                visibleZoom: 13...24, layer: 23,
                variants: [
                    StyleVariant(name: "Underground and underwater", tags: [TagCondition(key: "location", values: ["underground", "underwater"])], hidden: true),
                    StyleVariant(
                        name: "Towers and portals", subclasses: ["tower", "portal"],
                        point: PointStyle(radius: ZoomValue((14, 1.8), (17, 3.4)), color: .color(0x555555), outlineWidth: 0)),
                ]),
            .aerialway: ClassStyle(
                stroke: .line(0x555555, .constant(0.8), dash: [2, 3]), visibleZoom: 12...24, layer: 24),
            .piste: ClassStyle(
                stroke: .line(0x4F7FD6, ZoomValue((12, 1.0), (16, 2.0)), dash: [5, 3]), visibleZoom: 12...24,
                layer: 25),
            .roadMinor: ClassStyle(
                stroke: StrokeStyle(
                    color: .color(0xFFFFFF),
                    width: LineWidth(
                        points: ZoomValue((12, 0.8), (16, 2.5)),
                        ground: GroundWidth(metresPerLane: 3, defaultLanes: 2)),
                    casing: .init(color: .color(0xAAAAAA), extraPoints: ZoomValue((13, 0), (15, 0.6), (18, 1.2)))),
                label: LabelStyle(
                    size: ZoomValue((15, 8.5), (18, 10)), color: MapColor(hex: 0x555555), priority: 10, visibleZoom: 15...24),
                visibleZoom: 12...24, layer: 30, casingLayer: 29,
                bridge: BridgeStyle(casing: .init(color: .color(0x4F4F4F), extraPoints: ZoomValue((12, 0.6), (16, 1.8)))),
                tunnel: TunnelStyle(opacity: 0.5, dash: [5, 3])),
            // Service roads (driveways, parking aisles, yard roads): runnable like a street but finer, so a dense area is not a
            // tangle of white lines. They are in the mid band with the streets, and show with them from zoom 12.
            .roadService: ClassStyle(
                stroke: StrokeStyle(
                    color: .color(0xFFFFFF),
                    width: LineWidth(
                        points: ZoomValue((12, 0.5), (16, 1.6)),
                        ground: GroundWidth(metresPerLane: 3, defaultLanes: 1)),
                    casing: .init(color: .color(0xBBBBBB), extraPoints: ZoomValue((14, 0), (15, 0.4), (18, 1)))),
                label: LabelStyle(size: .constant(8), color: MapColor(hex: 0x666666), priority: 6, visibleZoom: 17...24),
                visibleZoom: 12...24, layer: 30, casingLayer: 29,
                bridge: BridgeStyle(casing: .init(color: .color(0x4F4F4F), extraPoints: ZoomValue((12, 0.5), (16, 1.4)))),
                tunnel: TunnelStyle(opacity: 0.5, dash: [4, 3])),
            .roadMajor: ClassStyle(
                stroke: StrokeStyle(
                    color: .color(0xCEC3AE),
                    width: LineWidth(
                        points: ZoomValue((8, 0.8), (12, 1.8), (16, 3.5)),
                        ground: GroundWidth(metresPerLane: 3, defaultLanes: 2)),
                    casing: .init(color: .color(0x847862), extraPoints: ZoomValue((10, 0.3), (14, 0.7), (18, 1.5)))),
                label: LabelStyle(size: .constant(10), color: MapColor(hex: 0x555555), priority: 15, visibleZoom: 12...24),
                layer: 31, casingLayer: 29,
                bridge: BridgeStyle(casing: .init(color: .color(0x4F4F4F), extraPoints: ZoomValue((12, 0.6), (16, 1.8)))),
                tunnel: TunnelStyle(opacity: 0.5, dash: [5, 3]),
                // Motorways and trunk roads are the roads that matter at low zoom: wider, a little darker and warmer than the other major roads. The roads are nearly grey (2026-12-11, a quarter of the saturation they had): vivid roads shouted over the paths and the labels.
                variants: [
                    StyleVariant(
                        name: "Motorways and trunk roads", subclasses: ["motorway", "trunk", "motorway_link", "trunk_link"],
                        stroke: StrokeStyle(
                            color: .color(0xBAA796),
                            width: LineWidth(
                                points: ZoomValue((8, 1.3), (12, 2.4), (16, 4.2)),
                                ground: GroundWidth(metresPerLane: 3, defaultLanes: 2)),
                            casing: .init(color: .color(0x746352), extraPoints: ZoomValue((10, 0.4), (14, 0.9), (18, 1.7)))),
                        layer: 32)
                ]),
            // Sidewalks and crossings: part of the street, so fainter and thinner than the paths a runner chooses.
            .pavement: ClassStyle(
                stroke: .line(0xD4BFB9, ZoomValue((15, 0.5), (18, 1.2))), visibleZoom: 15...24, layer: 38),
            .cliff: ClassStyle(
                stroke: .line(0x8C8279, ZoomValue((13, 0.8), (17, 1.6))), visibleZoom: 13...24, layer: 26),
            .track: ClassStyle(
                stroke: .line(0x6E5B48, ZoomValue((12, 1.0), (16, 2.0)), dash: [6, 2]),
                label: LabelStyle(size: .constant(8.5), color: MapColor(hex: 0x554537), priority: 8, visibleZoom: 15...24),
                visibleZoom: 12...24, layer: 40,
                bridge: BridgeStyle(casing: .init(color: .color(0x4F4F4F), extraPoints: ZoomValue((12, 0.5), (16, 1.2)))),
                tunnel: TunnelStyle(opacity: 0.45)),
            .path: ClassStyle(
                stroke: .line(0x9B5E53, ZoomValue((12, 1.0), (16, 2.0)), dash: [3, 2]),
                label: LabelStyle(size: .constant(8.5), color: MapColor(hex: 0x76473E), priority: 8, visibleZoom: 16...24),
                visibleZoom: 12...24, layer: 41,
                bridge: BridgeStyle(casing: .init(color: .color(0x4F4F4F), extraPoints: ZoomValue((12, 0.5), (16, 1.2)))),
                tunnel: TunnelStyle(opacity: 0.45)),
            .barrier: ClassStyle(stroke: .line(0x8A8A8A, .constant(0.6)), visibleZoom: 16...24, layer: 45),
            .tree: ClassStyle(
                point: PointStyle(radius: .constant(2), color: .color(0x7DB36B), outlineWidth: 0),
                visibleZoom: 17...24, layer: 50),
            .roadPoint: ClassStyle(
                point: PointStyle(radius: .constant(2), color: .color(0x888888), outlineWidth: 0),
                visibleZoom: 17...24, layer: 51),
            .transportStop: ClassStyle(
                point: PointStyle(radius: .constant(3), color: .color(0x2E6DB4)),
                label: LabelStyle(size: .constant(9), color: MapColor(hex: 0x2E6DB4), priority: 5),
                visibleZoom: 16...24, layer: 52),
            .poi: ClassStyle(
                point: PointStyle(radius: .constant(3), color: .color(0x7A7A7A)),
                label: LabelStyle(size: .constant(9), color: MapColor(hex: 0x555555), priority: 5),
                visibleZoom: 16...24, layer: 53),
            .poiAnchor: ClassStyle(
                point: PointStyle(radius: ZoomValue((15, 3), (17, 5)), color: .color(0x1E88E5)),
                label: LabelStyle(size: .constant(10), color: MapColor(hex: 0x1565C0), priority: 30),
                visibleZoom: 15...24, layer: 54),
            .peak: ClassStyle(
                point: PointStyle(radius: ZoomValue((12, 2.5), (15, 4)), color: .color(0x8D6E63)),
                label: LabelStyle(size: ZoomValue((12, 10), (15, 12)), color: MapColor(hex: 0x5D4037), priority: 40),
                visibleZoom: 12...24, layer: 60),
            // Names of places are thinned at low zoom: within 80 points of a larger place at zoom 10, growing to 300 points at zoom 3 and
            // below (a map of a whole region names only its largest cities), fading out by zoom 11, a place gets no name, so the density follows the country: a dense one (the Netherlands) names only its larger towns at
            // zoom 9, a sparse one (Norway) names its small ones too. Larger is the rank (city, town, village) and then the `population`.
            .place: ClassStyle(
                label: LabelStyle(
                    size: ZoomValue((8, 11), (14, 15)), color: MapColor(hex: 0x222222), haloWidth: 2.5, priority: 50,
                    thinningRadius: ZoomValue((3, 300), (5, 220), (8, 120), (10, 80), (11, 0)), cityThinningFactor: 0.4,
                    // The largest place in view has the full size; one with a hundredth of its people is written at half the size (and
                    // between them by the logarithm), at low zoom; by zoom 13 every place has the same size.
                    populationScale: PopulationScale(smallest: 0.5, decades: 2, strength: ZoomValue((10, 1), (13, 0)))),
                layer: 61),
        ],
        hillShade: .standard, contours: .standard)
}

extension HillShadeStyle {
    /// The shade of ``MapStyle/standard`` and ``MapStyle/winter``: strong, like a topographic map (the athlete's choice, IOS-165),
    /// fading in from zoom 9 and out above 16, where the 30 m heights would show as facets. Zoomed out the slopes are drawn steeper,
    /// or a hill a few samples wide would hardly show.
    public static let standard = HillShadeStyle(
        shadow: MapColor(hex: 0x243040, alpha: 199.0 / 255), highlight: MapColor(hex: 0xFFFDF5, alpha: 102.0 / 255),
        opacity: ZoomValue((9, 0), (10, 1), (16, 1), (17, 0)), exaggeration: ZoomValue((9, 4), (12, 2.5), (15, 1.8)))

    /// The shade of ``MapStyle/dark``: weaker and with no highlight, so hilly land doesn't turn black.
    public static let dark = HillShadeStyle(
        shadow: MapColor(hex: 0x000000, alpha: 115.0 / 255), highlight: MapColor(hex: 0xFFFFFF, alpha: 20.0 / 255),
        opacity: ZoomValue((9, 0), (10, 1), (16, 1), (17, 0)), exaggeration: ZoomValue((9, 4), (12, 2.5), (15, 1.8)))
}

extension ContourStyle {
    /// The contour lines of ``MapStyle/standard`` and ``MapStyle/winter``: brown, every 100 m from zoom 11, 50 m from 12, 20 m from
    /// 13.5 and 10 m from 15; every fifth line wider, with its height along it from zoom 14, giving way to every other name.
    public static let standard = ContourStyle(
        color: MapColor(hex: 0xA0703C, alpha: 191.0 / 255), width: ZoomValue((11, 0.4), (16, 0.7)), indexWidth: ZoomValue((11, 0.8), (16, 1.3)),
        intervals: [
            ContourInterval(fromZoom: 11, metres: 100), ContourInterval(fromZoom: 12, metres: 50), ContourInterval(fromZoom: 13.5, metres: 20),
            ContourInterval(fromZoom: 15, metres: 10),
        ],
        label: LabelStyle(
            size: ZoomValue((14, 9), (17, 11)), color: MapColor(hex: 0x8A5A2B), haloColor: MapColor(hex: 0xFFFFFF, alpha: 217.0 / 255),
            haloWidth: 2, priority: -100, visibleZoom: 14...24))

    /// The contour lines of ``MapStyle/dark``: the same lines in a lighter brown.
    public static let dark = ContourStyle(
        color: MapColor(hex: 0xB08A5E, alpha: 153.0 / 255), width: ZoomValue((11, 0.4), (16, 0.7)), indexWidth: ZoomValue((11, 0.8), (16, 1.3)),
        intervals: ContourStyle.standard.intervals,
        label: LabelStyle(
            size: ZoomValue((14, 9), (17, 11)), color: MapColor(hex: 0xC9A47A), haloColor: MapColor(hex: 0x1E1E1E, alpha: 217.0 / 255),
            haloWidth: 2, priority: -100, visibleZoom: 14...24))
}
