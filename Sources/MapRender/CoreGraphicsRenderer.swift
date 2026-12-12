import Foundation
import CoreGraphics
import CoreText
import FeatureStore
import MapStyle

/// Draws a ``MapScene`` into a `CGContext` with Core Graphics and Core Text.
///
/// The context must use screen points with the origin at the top-left corner and y growing downwards (flip it
/// first, as ``pngData(for:style:scale:)`` does). The renderer keeps no state: it only turns the scene's steps into
/// path, fill and stroke calls, so it is cheap to create and safe to share.
///
/// Order within a scene: background, the coarse underlay if there is one (painted out where the detail is), then every step (casings before fills, so crossing outlines join), with the
/// hill shade and contour lines of ``MapScene/terrain`` before the first step on their layers, then the overlays, then the labels on
/// top (the heights of the index contour lines among them, of the lowest priority).
public struct CoreGraphicsRenderer: MapRenderer {
    /// Creates a renderer.
    public init() {}

    /// Draws the scene into a context in screen points (origin top-left, y down).
    ///
    /// The data credit of the scene is drawn last, in the bottom-right corner, as the style's `MapStyle.attribution` asks.
    public func draw(_ scene: MapScene, style: MapStyle, into context: CGContext) {
        let viewport = scene.viewport
        context.saveGState()
        defer { context.restoreGState() }
        let view = CGRect(x: 0, y: 0, width: viewport.width, height: viewport.height)
        context.clip(to: view)
        context.setFillColor(style.background.cgColor)
        context.fill(view)

        if !scene.underlay.isEmpty {
            drawSteps(scene.underlay, viewport: viewport, style: style, in: context)
            // The detailed cells are cleared in one path, so no seam of the coarse map shows between two of them.
            context.setFillColor(style.background.cgColor)
            context.beginPath()
            for ring in scene.covered { addClosed(ring, to: context) }
            context.fillPath()
        }
        drawSteps(scene.steps, viewport: viewport, style: style, terrain: scene.terrain, in: context)
        drawOverlays(scene.overlays, in: context)
        drawLabels(scene, style: style, in: context)
        drawAttribution(scene, display: style.attribution, in: context)
    }

    private func drawSteps(
        _ steps: [SceneStep], viewport: MapViewport, style: MapStyle, terrain: SceneTerrain? = nil, in context: CGContext
    ) {
        let zoom = viewport.zoom
        // The hill shade and the contour lines go in before the first step on their layer, the shade first.
        var terrainParts: [(layer: Int, draw: () -> Void)] = []
        if let terrain {
            if let shade = terrain.shade, let shadeStyle = style.hillShade {
                terrainParts.append((shadeStyle.layer, { drawShade(shade, in: context) }))
            }
            if !terrain.contours.isEmpty, let contourStyle = style.contours {
                terrainParts.append((contourStyle.layer, { drawContours(terrain.contours, style: contourStyle, zoom: zoom, in: context) }))
            }
            terrainParts = terrainParts.enumerated().sorted { ($0.element.layer, $0.offset) < ($1.element.layer, $1.offset) }.map(\.element)
        }
        for sceneStep in steps {
            while let next = terrainParts.first, Self.layer(of: sceneStep.step, style: style) >= next.layer {
                next.draw()
                terrainParts.removeFirst()
            }
            guard let classStyle = style.style(for: sceneStep.step) else { continue }
            switch sceneStep.step.part {
            case .casing:
                guard let stroke = classStyle.stroke(for: sceneStep.step.structure), let casing = stroke.casing else { continue }
                let extra = casing.extraPoints.value(atZoom: zoom)
                guard extra > 0 else { continue }
                let color = casing.color.value(atZoom: zoom)
                // A translucent casing is drawn as one group and blended once. Stroked piece by piece, the places where
                // two lines overlap or join would be blended twice and show darker.
                let translucent = color.alpha < 1
                context.saveGState()
                if translucent {
                    context.setAlpha(color.alpha)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                }
                context.setStrokeColor(MapColor(red: color.red, green: color.green, blue: color.blue).cgColor)
                let opaque = MapColor(red: color.red, green: color.green, blue: color.blue)
                for line in sceneStep.lines {
                    let width = stroke.width.resolved(atZoom: zoom, metresPerPoint: viewport.metresPerPoint, lanes: line.lanes)
                    strokeLine(
                        line, width: width + 2 * extra, stroke: stroke, dashed: false, color: opaque, extra: extra,
                        taperLength: Self.taperLength(for: viewport), in: context)
                }
                if translucent { context.endTransparencyLayer() }
                context.restoreGState()
            case .body:
                drawBody(sceneStep, classStyle: classStyle, viewport: viewport, in: context)
            }
        }
        for part in terrainParts { part.draw() }
    }

    /// The layer a step is drawn on, as ``MapStyle/drawSteps(atZoom:)`` sorted it.
    static func layer(of step: DrawStep, style: MapStyle) -> Int {
        guard let classStyle = style.style(for: step) else { return .min }
        let base = step.part == .casing ? (classStyle.casingLayer ?? classStyle.layer) : classStyle.layer
        switch step.structure {
        case .ground: return base
        case .bridge: return MapStyle.bridgeLayerOffset + base
        case .tunnel: return MapStyle.tunnelLayer
        }
    }

    // MARK: Terrain

    /// Draws the hill shade, its pixels stretched over the view and smoothed between them.
    private func drawShade(_ shade: SceneShade, in context: CGContext) {
        guard let provider = CGDataProvider(data: Data(shade.pixels) as CFData),
            let image = CGImage(
                width: shade.columns, height: shade.rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: shade.columns * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return }
        let rect = CGRect(
            x: shade.origin.x - shade.spacing / 2, y: shade.origin.y - shade.spacing / 2, width: Double(shade.columns) * shade.spacing,
            height: Double(shade.rows) * shade.spacing)
        context.saveGState()
        defer { context.restoreGState() }
        context.interpolationQuality = .high
        // The context is y-down; an image is drawn y-up, so turn it over round its own rectangle.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
    }

    /// Strokes the contour lines, the index lines wider, each kind in one path.
    private func drawContours(_ contours: [SceneContour], style: ContourStyle, zoom: Double, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let colour = style.color
        let translucent = colour.alpha < 1
        if translucent {
            context.setAlpha(colour.alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        context.setStrokeColor(MapColor(red: colour.red, green: colour.green, blue: colour.blue).cgColor)
        for isIndex in [false, true] {
            let width = (isIndex ? style.indexWidth : style.width).value(atZoom: zoom)
            guard width > 0 else { continue }
            context.setLineWidth(width)
            context.beginPath()
            for contour in contours where contour.isIndex == isIndex && contour.points.count >= 2 {
                context.move(to: CGPoint(x: contour.points[0].x, y: contour.points[0].y))
                for point in contour.points.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: point.y)) }
            }
            context.strokePath()
        }
        if translucent { context.endTransparencyLayer() }
    }

    // MARK: Overlays

    /// Draws overlay items alone, as a scene draws them over the map: for a layer drawn over the map image, such as a map view's
    /// live overlays. The context is in screen points, origin top-left, y down.
    public func drawOverlays(_ items: [OverlayItem], in context: CGContext) {
        for item in items {
            switch item {
            case .line(let line): strokeOverlay(line.points, style: line.style, in: context)
            case .polygon(let polygon):
                if let fill = polygon.fill {
                    context.setFillColor(fill.cgColor)
                    context.beginPath()
                    for ring in polygon.rings { addClosed(ring, to: context) }
                    context.fillPath(using: .evenOdd)
                }
                if let outline = polygon.outline {
                    for ring in polygon.rings where ring.count >= 3 { strokeOverlay(ring + [ring[0]], style: outline, in: context) }
                }
            case .marker(let marker): drawMarker(marker, in: context)
            }
        }
    }

    /// A line with its casing under it. Each is stroked in one piece, so a translucent line is no darker where it crosses itself.
    private func strokeOverlay(_ points: [ScreenPoint], style: OverlayLineStyle, in context: CGContext) {
        guard points.count >= 2 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round)
        context.setLineJoin(.round)
        func stroke(color: MapColor, width: Double, dash: [Double]) {
            guard width > 0 else { return }
            // A translucent stroke is blended as a group, not piece by piece; an opaque one needs no layer, which matters when there are
            // thousands of lines.
            let translucent = color.alpha < 1
            if translucent {
                context.setAlpha(color.alpha)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            context.setStrokeColor(MapColor(red: color.red, green: color.green, blue: color.blue).cgColor)
            context.setLineWidth(width)
            context.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) })
            context.beginPath()
            context.move(to: CGPoint(x: points[0].x, y: points[0].y))
            for point in points.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: point.y)) }
            context.strokePath()
            if translucent { context.endTransparencyLayer() }
        }
        if let casing = style.casing {
            stroke(color: casing.color, width: style.width + 2 * casing.extraPoints, dash: style.dash)
        }
        stroke(color: style.color, width: style.width, dash: style.dash)
    }

    private func drawMarker(_ marker: OverlayMarker, in context: CGContext) {
        guard marker.radius > 0 else { return }
        let centre = CGPoint(x: marker.center.x, y: marker.center.y)
        if let outline = marker.outline, marker.outlineWidth > 0 {
            let outer = marker.radius + marker.outlineWidth
            context.setFillColor(outline.cgColor)
            context.fillEllipse(in: CGRect(x: centre.x - outer, y: centre.y - outer, width: 2 * outer, height: 2 * outer))
        }
        context.setFillColor(marker.fill.cgColor)
        context.fillEllipse(in: CGRect(x: centre.x - marker.radius, y: centre.y - marker.radius, width: 2 * marker.radius, height: 2 * marker.radius))
    }

    /// Draws the data credit in the bottom-right corner, small, on a light halo so it stays readable.
    ///
    /// What is drawn follows the style's `AttributionDisplay`: the full credit, a short mark, or nothing.
    private func drawAttribution(_ scene: MapScene, display: AttributionDisplay, in context: CGContext) {
        guard let text = display.text(for: scene.attribution) else { return }
        let fontSize = 8.0
        let size = Self.measure(text, fontSize)
        let origin = ScreenPoint(
            x: max(scene.viewport.width - size.width - 4, 2), y: max(scene.viewport.height - size.height - 3, 0))
        let label = PlacedLabel(
            text: text, origin: origin, width: size.width, height: size.height, fontSize: fontSize,
            style: LabelStyle(size: ZoomValue(constant: fontSize), color: MapColor(hex: 0x333333), haloWidth: 2))
        drawLabel(label, in: context)
    }

    // MARK: Body

    private func drawBody(_ step: SceneStep, classStyle: ClassStyle, viewport: MapViewport, in context: CGContext) {
        let zoom = viewport.zoom
        // The pieces of one object (an area that was cut at cell borders, the sea of every cell) are filled as ONE path. Filled one by
        // one, two pieces that meet at a cell border each cover half of the pixels along it, so the background shows through as a thin
        // light line; filled together, the coverage of the pixels along the shared edge adds up to all of it. (A hairline stroke in the
        // fill colour was used to hide this, but it also drew sea-coloured lines across the land along the cell grid; see the
        // architecture document.)
        if let fill = classStyle.fill {
            let color = fill.color.value(atZoom: zoom)
            context.setFillColor(color.cgColor)
            // A way and a relation can have the same ID, so the object is the pair.
            struct Object: Hashable { let type: StoredObjectType; let id: Int64 }
            var order: [Object] = []
            var rings: [Object: [[ScreenPoint]]] = [:]
            for area in step.areas where !area.isIncomplete {
                let object = Object(type: area.objectType, id: area.objectID)
                if rings[object] == nil { order.append(object) }
                rings[object, default: []] += area.rings
            }
            for object in order {
                context.beginPath()
                for ring in rings[object] ?? [] { addClosed(ring, to: context) }
                context.fillPath(using: .evenOdd)
            }
        }
        if let stroke = classStyle.stroke {
            context.setStrokeColor(stroke.color.value(atZoom: zoom).cgColor)
            let width = stroke.width.resolved(atZoom: zoom, metresPerPoint: viewport.metresPerPoint, lanes: nil)
            for area in step.areas {
                for run in area.outline { strokePath(run, width: width, stroke: stroke, dashed: true, in: context) }
            }
        }
        if let stroke = classStyle.stroke(for: step.step.structure) {
            context.setStrokeColor(stroke.color.value(atZoom: zoom).cgColor)
            let color = stroke.color.value(atZoom: zoom)
            // The strip between the carriageways of a divided road, in the colour of the road, with a divider line along its
            // middle in the colour of the road's outline. A hairline closes the seams of the fill.
            if !step.medians.isEmpty, color.alpha >= 1 {
                context.setFillColor(color.cgColor)
                context.setStrokeColor(color.cgColor)
                context.setLineWidth(0.5)
                context.setLineJoin(.round)
                for median in step.medians {
                    context.beginPath()
                    addClosed(median.ring, to: context)
                    context.drawPath(using: .fillStroke)
                }
                if let casing = stroke.casing {
                    let divider = casing.color.value(atZoom: zoom)
                    var flat = stroke
                    flat.cap = .butt
                    flat.join = .round
                    context.setStrokeColor(divider.cgColor)
                    for median in step.medians {
                        strokePath(median.divider, width: max(0.6, casing.extraPoints.value(atZoom: zoom)), stroke: flat, dashed: false, in: context)
                    }
                    context.setStrokeColor(color.cgColor)
                }
            }
            for line in step.lines {
                let width = stroke.width.resolved(atZoom: zoom, metresPerPoint: viewport.metresPerPoint, lanes: line.lanes)
                strokeLine(
                    line, width: width, stroke: stroke, dashed: true, color: color, extra: 0,
                    taperLength: Self.taperLength(for: viewport), in: context)
            }
        }
        if let point = classStyle.point {
            let radius = point.radius.value(atZoom: zoom)
            for item in step.points {
                let rect = CGRect(x: item.position.x - radius, y: item.position.y - radius, width: 2 * radius, height: 2 * radius)
                context.setFillColor(point.color.value(atZoom: zoom).cgColor)
                context.fillEllipse(in: rect)
                if point.outlineWidth > 0 {
                    context.setStrokeColor(point.outlineColor.cgColor)
                    context.setLineWidth(point.outlineWidth)
                    context.strokeEllipse(in: rect)
                }
            }
        }
    }

    /// Strokes a line. A line that ends flat at one end or both (where a bridge or a tunnel starts) is stroked with flat
    /// caps, and the end that is not flat gets its round cap drawn as a circle, so a junction with another road stays filled.
    /// A dashed line has its own dash caps and is only given flat ends.
    ///
    /// A road with a ``SceneLine/startWidth`` or ``SceneLine/endWidth`` is stroked in short pieces whose width changes
    /// from that width to its own over the first or last stretch (``taperLength(for:)``), so a change in lane count is a
    /// gradual widening instead of a step. A dashed line is not tapered.
    private func strokeLine(
        _ line: SceneLine, width: Double, stroke: StrokeStyle, dashed: Bool, color: MapColor, extra: Double, taperLength: Double,
        in context: CGContext
    ) {
        let solid = !(dashed && !stroke.dash.isEmpty)
        if solid, line.points.count >= 2, line.startWidth != nil || line.endWidth != nil {
            strokeTapered(
                line, width: width, stroke: stroke, color: color, startWidth: line.startWidth.map { $0 + 2 * extra },
                endWidth: line.endWidth.map { $0 + 2 * extra }, taperLength: taperLength, in: context)
            return
        }
        guard line.flatStart || line.flatEnd, stroke.cap == .round else {
            strokePath(line.points, width: width, stroke: stroke, dashed: dashed, in: context)
            return
        }
        var flat = stroke
        flat.cap = .butt
        strokePath(line.points, width: width, stroke: flat, dashed: dashed, in: context)
        guard !(dashed && !stroke.dash.isEmpty), width > 0 else { return }
        context.setFillColor(color.cgColor)
        for (isFlat, end) in [(line.flatStart, line.points.first), (line.flatEnd, line.points.last)] where !isFlat {
            guard let end else { continue }
            context.fillEllipse(in: CGRect(x: end.x - width / 2, y: end.y - width / 2, width: width, height: width))
        }
    }

    /// The length of the stretch over which a road blends from one width to another: about 15 m, and not less than 8 points.
    static func taperLength(for viewport: MapViewport) -> Double {
        max(8, 15 / max(viewport.metresPerPoint, 1e-9))
    }

    private func strokeTapered(
        _ line: SceneLine, width: Double, stroke: StrokeStyle, color: MapColor, startWidth: Double?, endWidth: Double?,
        taperLength: Double, in context: CGContext
    ) {
        let points = line.points
        var cumulative = [0.0]
        for index in 1..<points.count {
            cumulative.append(cumulative[index - 1] + hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y))
        }
        let total = cumulative[cumulative.count - 1]
        guard total > 0 else { return }
        let startLength = startWidth == nil ? 0 : min(taperLength, total * 0.45)
        let endLength = endWidth == nil ? 0 : min(taperLength, total * 0.45)
        func widthAt(_ distance: Double) -> Double {
            if let startWidth, startLength > 0, distance < startLength {
                return startWidth + (width - startWidth) * distance / startLength
            }
            if let endWidth, endLength > 0, distance > total - endLength {
                return endWidth + (width - endWidth) * (total - distance) / endLength
            }
            return width
        }
        // Piece boundaries: short pieces over the blends, one piece for what lies between them.
        let pieceLength = 3.0
        var bounds = [0.0]
        if startLength > 0 {
            let count = max(4, Int((startLength / pieceLength).rounded(.up)))
            bounds += (1...count).map { startLength * Double($0) / Double(count) }
        }
        if endLength > 0 {
            let coreEnd = total - endLength
            if coreEnd > bounds[bounds.count - 1] + 1e-6 { bounds.append(coreEnd) }
            let count = max(4, Int((endLength / pieceLength).rounded(.up)))
            bounds += (1...count).map { coreEnd + endLength * Double($0) / Double(count) }
        } else if bounds[bounds.count - 1] < total {
            bounds.append(total)
        }
        let overlap = 0.75
        var flat = stroke
        flat.cap = .butt
        for index in 1..<bounds.count where bounds[index] > bounds[index - 1] {
            // Each piece runs a little into its neighbours, so anti-aliasing leaves no seam between them.
            let piece = Self.slice(
                points, cumulative: cumulative, from: max(bounds[index - 1] - overlap, 0), to: min(bounds[index] + overlap, total))
            strokePath(piece, width: widthAt((bounds[index - 1] + bounds[index]) / 2), stroke: flat, dashed: false, in: context)
        }
        // The ends that are not flat get their round cap as a circle of the width they have, if the line has round caps:
        // a bridge or a tunnel has flat ends (see `ClassStyle.stroke(for:)`) and so gets none.
        guard stroke.cap == .round else { return }
        context.setFillColor(color.cgColor)
        for (isFlat, end, distance) in [(line.flatStart, points[0], 0.0), (line.flatEnd, points[points.count - 1], total)] where !isFlat {
            let diameter = widthAt(distance)
            guard diameter > 0 else { continue }
            context.fillEllipse(in: CGRect(x: end.x - diameter / 2, y: end.y - diameter / 2, width: diameter, height: diameter))
        }
    }

    /// The part of a polyline between two distances along it.
    static func slice(_ points: [ScreenPoint], cumulative: [Double], from start: Double, to end: Double) -> [ScreenPoint] {
        func point(at distance: Double) -> ScreenPoint {
            var index = 0
            while index < points.count - 2, cumulative[index + 1] < distance { index += 1 }
            let span = cumulative[index + 1] - cumulative[index]
            let t = span > 0 ? min(max((distance - cumulative[index]) / span, 0), 1) : 0
            return ScreenPoint(
                x: points[index].x + (points[index + 1].x - points[index].x) * t,
                y: points[index].y + (points[index + 1].y - points[index].y) * t)
        }
        var result = [point(at: start)]
        for index in points.indices where cumulative[index] > start && cumulative[index] < end { result.append(points[index]) }
        result.append(point(at: end))
        return result
    }

    private func strokePath(_ points: [ScreenPoint], width: Double, stroke: StrokeStyle, dashed: Bool, in context: CGContext) {
        guard points.count >= 2, width > 0 else { return }
        context.setLineWidth(width)
        context.setLineCap(stroke.cap.cgLineCap)
        context.setLineJoin(stroke.join.cgLineJoin)
        context.setLineDash(phase: 0, lengths: dashed ? stroke.dash.map { CGFloat($0) } : [])
        context.beginPath()
        context.move(to: CGPoint(x: points[0].x, y: points[0].y))
        for point in points.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: point.y)) }
        context.strokePath()
        context.setLineDash(phase: 0, lengths: [])
    }

    private func addClosed(_ ring: [ScreenPoint], to context: CGContext) {
        guard let first = ring.first, ring.count >= 3 else { return }
        context.move(to: CGPoint(x: first.x, y: first.y))
        for point in ring.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: point.y)) }
        context.closePath()
    }

    // MARK: Labels

    private func drawLabels(_ scene: MapScene, style: MapStyle, in context: CGContext) {
        var coarse = scene
        coarse.steps = scene.underlay
        let labels = LabelPlacer.place(
            LabelCandidates.collect(from: scene, style: style),
            lines: LabelCandidates.collectLines(from: scene, style: style) + LabelCandidates.contourLabels(of: scene, style: style),
            under: LabelCandidates.collect(from: coarse, style: style),
            viewWidth: scene.viewport.width, viewHeight: scene.viewport.height,
            padding: style.labels.padding, maximumCount: style.labels.maximumCount,
            characterOffsets: Self.characterOffsets, measure: Self.measure)
        for label in labels { drawLabel(label, in: context) }
    }

    private func drawLabel(_ label: PlacedLabel, in context: CGContext) {
        if !label.glyphs.isEmpty {
            drawAlongLine(label, in: context)
            return
        }
        let line = Self.line(for: label.text, fontSize: label.fontSize)
        context.saveGState()
        defer { context.restoreGState() }
        // Core Text draws upright in a y-up space; the view is y-down, so flip around the baseline.
        context.translateBy(x: label.origin.x, y: label.origin.y + Self.ascent(of: line))
        drawFlipped(line, style: label.style, in: context)
    }

    /// Draws the letters of a label one by one, each turned to the direction of the line. All halos come first, so that the
    /// halo of a letter does not cut into its neighbour.
    private func drawAlongLine(_ label: PlacedLabel, in context: CGContext) {
        for pass in [LabelPass.halo, .fill] {
            for glyph in label.glyphs {
                let line = Self.line(for: glyph.text, fontSize: label.fontSize)
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
                context.saveGState()
                context.translateBy(x: glyph.position.x, y: glyph.position.y)
                context.rotate(by: glyph.angle)
                // The middle of the text height sits on the line, the middle of the advance on the letter's position.
                context.translateBy(x: -glyph.width / 2, y: Double(ascent - descent) / 2)
                drawFlipped(line, style: label.style, pass: pass, in: context)
                context.restoreGState()
            }
        }
    }

    private enum LabelPass { case halo, fill, both }

    /// Draws a line of text with its baseline at the origin, upright in the y-down view: halo first, then fill.
    private func drawFlipped(_ line: CTLine, style: LabelStyle, pass: LabelPass = .both, in context: CGContext) {
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        if style.haloWidth > 0, pass != .fill {
            context.setTextDrawingMode(.stroke)
            context.setStrokeColor(style.haloColor.cgColor)
            context.setLineWidth(style.haloWidth * 2)
            context.setLineJoin(.round)
            CTLineDraw(line, context)
        }
        guard pass != .halo else { return }
        // CTLineDraw moves the text position to the end of the line: start the fill pass at the same place.
        context.textPosition = .zero
        context.setTextDrawingMode(.fill)
        context.setFillColor(style.color.cgColor)
        CTLineDraw(line, context)
    }

    /// Where each character of a text starts, in points, with the total width last, so the letters keep the spacing of
    /// the whole line when they are drawn one by one along a curve.
    static func characterOffsets(_ text: String, _ fontSize: Double) -> [Double] {
        let line = line(for: text, fontSize: fontSize)
        var offsets: [Double] = []
        var index = 0
        for character in text {
            offsets.append(Double(CTLineGetOffsetForStringIndex(line, index, nil)))
            index += character.utf16.count
        }
        offsets.append(Double(CTLineGetTypographicBounds(line, nil, nil, nil)))
        return offsets
    }

    static func line(for text: String, fontSize: Double) -> CTLine {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorFromContextAttributeName: true]
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
    }

    static func ascent(of line: CTLine) -> Double {
        var ascent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, nil, nil)
        return Double(ascent)
    }

    static func measure(_ text: String, _ fontSize: Double) -> (width: Double, height: Double) {
        let line = line(for: text, fontSize: fontSize)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return (Double(width), Double(ascent + descent))
    }
}

extension LineCap {
    var cgLineCap: CGLineCap {
        switch self {
        case .butt: .butt
        case .round: .round
        case .square: .square
        }
    }
}

extension LineJoin {
    var cgLineJoin: CGLineJoin {
        switch self {
        case .miter: .miter
        case .round: .round
        case .bevel: .bevel
        }
    }
}
