import FeatureStore

/// Chooses where labels go so that none overlaps another label or a point symbol.
///
/// Greedy and deterministic: candidates are tried in order of priority (highest first, then OSM ID), and each takes
/// the first of its positions that is free and inside the view. A candidate with no free position is dropped.
/// Point labels try right, left, above and below the symbol; area labels sit centred on their anchor; labels along lines
/// run along the line where it is straight enough, see ``LineLabelCandidate``.
public enum LabelPlacer {
    /// Places labels.
    ///
    /// - Parameters:
    ///   - candidates: The names of points and areas to place. Only the first candidate per `objectID` is used, so give the
    ///     best one first.
    ///   - lines: The names of lines. They compete with the others by priority. A line can carry its name more than once.
    ///   - under: The names of a coarse map under the detailed one. They are placed after all others, in the room that is left, and
    ///     their IDs are counted apart from those of `candidates`.
    ///   - viewWidth: The width of the view in points.
    ///   - viewHeight: The height of the view in points.
    ///   - padding: The clear space kept around each label, in points. Larger values give fewer labels.
    ///   - maximumCount: The most labels to place, or `nil` for no limit. The highest priority labels stay.
    ///   - characterOffsets: For a text and a font size, where each character starts along the text, in points, with the
    ///     total width as the last value (one more value than there are characters). `nil` spaces the characters evenly.
    ///   - measure: Returns the size of a text box for a text and a font size, in points.
    /// - Returns: The labels that found a place, in priority order.
    public static func place(
        _ candidates: [LabelCandidate], lines: [LineLabelCandidate] = [], under: [LabelCandidate] = [], viewWidth: Double,
        viewHeight: Double,
        padding: Double = 2, maximumCount: Int? = nil,
        characterOffsets: ((String, Double) -> [Double])? = nil,
        measure: (String, Double) -> (width: Double, height: Double)
    ) -> [PlacedLabel] {
        var occupied: [ScreenBounds] = (candidates + under).compactMap { candidate in
            guard candidate.symbolRadius > 0 else { return nil }
            let r = candidate.symbolRadius
            return ScreenBounds(of: [
                ScreenPoint(x: candidate.anchor.x - r, y: candidate.anchor.y - r),
                ScreenPoint(x: candidate.anchor.x + r, y: candidate.anchor.y + r),
            ])
        }
        enum Item {
            case point(LabelCandidate)
            case line(LineLabelCandidate)
        }
        // The layer is 0 for the map and 1 for what lies under it.
        var ordered: [(layer: Int, priority: Int, objectID: Int64, text: String, item: Item)] = candidates.map {
            (0, $0.style.priority, $0.objectID, $0.text, .point($0))
        }
        ordered += lines.map { (0, $0.style.priority, $0.objectID, $0.text, .line($0)) }
        ordered += under.map { (1, $0.style.priority, $0.objectID, $0.text, .point($0)) }
        ordered.sort { ($0.layer, $1.priority, $0.objectID, $0.text) < ($1.layer, $0.priority, $1.objectID, $1.text) }

        // The IDs seen, by layer: a coarse map numbers its features its own way.
        var seen: [Set<Int64>] = [[], []]
        var placed: [PlacedLabel] = []
        var lineState = LineLabelState()
        for entry in ordered {
            if let maximumCount, placed.count >= maximumCount { break }
            switch entry.item {
            case .line(let candidate):
                let parts = lineParts(of: candidate, characterOffsets: characterOffsets, measure: measure)
                let remaining = maximumCount.map { $0 - placed.count }
                placed += placeAlongLine(
                    candidate, parts: parts, viewWidth: viewWidth, viewHeight: viewHeight, padding: padding,
                    remaining: remaining, occupied: &occupied, state: &lineState)
            case .point(let candidate):
                guard !seen[entry.layer].contains(candidate.objectID) else { continue }
                let size = measure(candidate.text, candidate.fontSize)
                guard size.width > 0, size.height > 0 else { continue }
                // The name of an area that is far narrower than the name is left out: it would lie over the shore and the land.
                if let fit = candidate.fitWidth, size.width > fit * Self.areaLabelOverflow { continue }
                for origin in positions(for: candidate, width: size.width, height: size.height) {
                    let box = ScreenBounds(of: [
                        ScreenPoint(x: origin.x - padding, y: origin.y - padding),
                        ScreenPoint(x: origin.x + size.width + padding, y: origin.y + size.height + padding),
                    ])
                    guard let box, box.minX >= 0, box.minY >= 0, box.maxX <= viewWidth, box.maxY <= viewHeight,
                          !occupied.contains(where: { $0.intersects(box) })
                    else { continue }
                    occupied.append(box)
                    seen[entry.layer].insert(candidate.objectID)
                    placed.append(PlacedLabel(
                        text: candidate.text, origin: origin, width: size.width, height: size.height,
                        fontSize: candidate.fontSize, style: candidate.style))
                    break
                }
            }
        }
        return placed
    }

    /// How many times wider than the water at its anchor the name of an area may be: a long narrow lake is named across, a pond is not.
    static let areaLabelOverflow = 2.5

    private static func positions(for candidate: LabelCandidate, width: Double, height: Double) -> [ScreenPoint] {
        let a = candidate.anchor
        guard candidate.symbolRadius > 0 else {
            return [ScreenPoint(x: a.x - width / 2, y: a.y - height / 2)]
        }
        let gap = candidate.symbolRadius + 3
        return [
            ScreenPoint(x: a.x + gap, y: a.y - height / 2),
            ScreenPoint(x: a.x - gap - width, y: a.y - height / 2),
            ScreenPoint(x: a.x - width / 2, y: a.y - gap - height),
            ScreenPoint(x: a.x - width / 2, y: a.y + gap),
        ]
    }
}
