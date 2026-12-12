import MapStyle

/// Traces the contour lines of a view through its height samples (IOS-165), with marching squares.
///
/// Each square of four samples that a height crosses gets a piece of line between the crossings on its sides; pieces that share a side
/// are joined into lines, which are smoothed once (Chaikin) so the grid doesn't show as corners. A square whose two opposite corners
/// lie above (a saddle) is split by the mean of its corners. Squares with a sample without a height are left out, so lines stop at the
/// edge of the heights.
enum ContourTracer {
    /// Lines shorter than this, in points, are left out: specks of noise in flat land.
    static let shortest = 8.0

    /// The contour lines at every multiple of `interval`, 0 m left out (the coast, which the map draws itself).
    ///
    /// - Parameters:
    ///   - samples: The heights of the view.
    ///   - interval: Metres between two lines.
    ///   - isIndex: Whether the line at a height is an index line.
    static func contours(of samples: TerrainSamples, interval: Double, isIndex: (Double) -> Bool) -> [SceneContour] {
        guard interval > 0, samples.columns >= 2, samples.rows >= 2 else { return [] }
        let columns = samples.columns
        // The pieces of each level, by the number of the level: two sides each, numbered as below.
        var pieces: [Int: [(Int, Int)]] = [:]
        samples.heights.withUnsafeBufferPointer { z in
            for row in 0..<(samples.rows - 1) {
                for column in 0..<(columns - 1) {
                    let topLeft = z[row * columns + column], topRight = z[row * columns + column + 1]
                    let bottomLeft = z[(row + 1) * columns + column], bottomRight = z[(row + 1) * columns + column + 1]
                    let low = min(topLeft, topRight, bottomLeft, bottomRight), high = max(topLeft, topRight, bottomLeft, bottomRight)
                    guard !(topLeft + topRight + bottomLeft + bottomRight).isNaN else { continue }
                    let first = Int((Double(low) / interval).rounded(.up)), last = Int((Double(high) / interval).rounded(.down))
                    guard first <= last else { continue }
                    let top = side(row, column, columns, vertical: false), bottom = side(row + 1, column, columns, vertical: false)
                    let left = side(row, column, columns, vertical: true), right = side(row, column + 1, columns, vertical: true)
                    for level in first...last where level != 0 {
                        let height = Float(Double(level) * interval)
                        // A corner exactly at the height counts as above, so a crossing never falls on a corner twice.
                        let index = (topLeft >= height ? 8 : 0) | (topRight >= height ? 4 : 0) | (bottomRight >= height ? 2 : 0)
                            | (bottomLeft >= height ? 1 : 0)
                        let centreAbove = (topLeft + topRight + bottomLeft + bottomRight) / 4 >= height
                        for piece in Self.pieces(index, top: top, right: right, bottom: bottom, left: left, centreAbove: centreAbove) {
                            pieces[level, default: []].append(piece)
                        }
                    }
                }
            }
        }
        var contours: [SceneContour] = []
        for level in pieces.keys.sorted() {
            let height = Double(level) * interval
            for chain in join(pieces[level]!) {
                let points = smoothed(chain.map { point(on: $0, height: Float(height), samples: samples) })
                guard length(of: points) >= shortest else { continue }
                contours.append(SceneContour(points: points, height: height, isIndex: isIndex(height)))
            }
        }
        return contours
    }

    /// The number of a side of a square: the horizontal side from sample (row, column) to the right, or the vertical one down.
    private static func side(_ row: Int, _ column: Int, _ columns: Int, vertical: Bool) -> Int {
        (row * columns + column) * 2 + (vertical ? 1 : 0)
    }

    /// The pieces of line in a square, by which corners lie above (top left 8, top right 4, bottom right 2, bottom left 1).
    private static func pieces(_ index: Int, top: Int, right: Int, bottom: Int, left: Int, centreAbove: Bool) -> [(Int, Int)] {
        switch index {
        case 1, 14: [(left, bottom)]
        case 2, 13: [(bottom, right)]
        case 3, 12: [(left, right)]
        case 4, 11: [(top, right)]
        case 6, 9: [(top, bottom)]
        case 7, 8: [(left, top)]
        // Saddles: when the middle is above, the two corners below are cut off; otherwise the two above are.
        case 5: centreAbove ? [(left, top), (bottom, right)] : [(top, right), (left, bottom)]
        case 10: centreAbove ? [(top, right), (left, bottom)] : [(left, top), (bottom, right)]
        default: []
        }
    }

    /// Joins pieces that share a side into lines of sides; a closed line ends with its first side.
    private static func join(_ pieces: [(Int, Int)]) -> [[Int]] {
        var bySide: [Int: [Int]] = [:]
        for (number, piece) in pieces.enumerated() {
            bySide[piece.0, default: []].append(number)
            bySide[piece.1, default: []].append(number)
        }
        var used = [Bool](repeating: false, count: pieces.count)
        var chains: [[Int]] = []
        func walk(from side: Int) -> [Int] {
            var chain = [side]
            var current = side
            while let next = bySide[current]?.first(where: { !used[$0] }) {
                used[next] = true
                current = pieces[next].0 == current ? pieces[next].1 : pieces[next].0
                chain.append(current)
            }
            return chain
        }
        // Open lines first, from an end (a side with one piece), then the closed ones.
        for (side, numbers) in bySide.sorted(by: { $0.key < $1.key }) where numbers.count == 1 && !used[numbers[0]] {
            chains.append(walk(from: side))
        }
        for number in pieces.indices where !used[number] {
            chains.append(walk(from: pieces[number].0))
        }
        return chains
    }

    /// Where the height crosses a side, between its two samples.
    private static func point(on side: Int, height: Float, samples: TerrainSamples) -> ScreenPoint {
        let vertical = side % 2 == 1
        let sample = side / 2
        let row = sample / samples.columns, column = sample % samples.columns
        let from = samples[row, column]
        let to = vertical ? samples[row + 1, column] : samples[row, column + 1]
        let t = Double(from == to ? 0.5 : (height - from) / (to - from))
        return ScreenPoint(
            x: samples.origin.x + (Double(column) + (vertical ? 0 : t)) * samples.spacing,
            y: samples.origin.y + (Double(row) + (vertical ? t : 0)) * samples.spacing)
    }

    /// One pass of Chaikin's corner cutting; an open line keeps its ends, a closed one stays closed.
    static func smoothed(_ points: [ScreenPoint]) -> [ScreenPoint] {
        guard points.count >= 3 else { return points }
        let closed = points.first == points.last
        var result: [ScreenPoint] = closed ? [] : [points[0]]
        for (p, q) in zip(points, points.dropFirst()) {
            result.append(ScreenPoint(x: 0.75 * p.x + 0.25 * q.x, y: 0.75 * p.y + 0.25 * q.y))
            result.append(ScreenPoint(x: 0.25 * p.x + 0.75 * q.x, y: 0.25 * p.y + 0.75 * q.y))
        }
        result.append(closed ? result[0] : points[points.count - 1])
        return result
    }

    private static func length(of points: [ScreenPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { sum, pair in
            let dx = pair.1.x - pair.0.x, dy = pair.1.y - pair.0.y
            return sum + (dx * dx + dy * dy).squareRoot()
        }
    }
}
