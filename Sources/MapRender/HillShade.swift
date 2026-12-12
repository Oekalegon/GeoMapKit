import Foundation
import MapStyle

/// Works out the hill shade of a view from its height samples (IOS-165).
///
/// The slope at each sample comes from the eight round it (Horn's method, as GDAL's `gdaldem hillshade` does it); the light falls on
/// it from the style's direction on the screen. A slope lit less than flat land gets the shadow colour, more than flat land the highlight
/// colour, each as strong as the difference; flat land gets nothing, so the map's own colours show through unchanged.
enum HillShade {
    /// The shade of `samples`, one pixel per sample inside the outer ring; `nil` when no sample has a height.
    ///
    /// - Parameters:
    ///   - samples: The heights of the view.
    ///   - metresPerPoint: The scale of the view, for the slope.
    ///   - style: Colours, light and exaggeration.
    ///   - zoom: The zoom of the view.
    ///   - opacity: The style's opacity at the zoom, 0 to 1.
    static func shade(
        of samples: TerrainSamples, metresPerPoint: Double, style: HillShadeStyle, zoom: Double, opacity: Double
    ) -> SceneShade? {
        let columns = samples.columns - 2, rows = samples.rows - 2
        guard columns > 0, rows > 0, opacity > 0 else { return nil }
        let cell = samples.spacing * metresPerPoint
        let exaggeration = max(style.exaggeration.value(atZoom: zoom), 0)
        let azimuth = style.azimuth * .pi / 180, altitude = style.altitude * .pi / 180
        // Towards the light, on the screen: x to the right, y down.
        let light = (x: cos(altitude) * sin(azimuth), y: -cos(altitude) * cos(azimuth), z: sin(altitude))
        let flat = light.z
        let shadow = colour(style.shadow), highlight = colour(style.highlight)
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        var any = false
        let width = samples.columns
        samples.heights.withUnsafeBufferPointer { z in
            for row in 0..<rows {
                for column in 0..<columns {
                    let top = row * width + column, middle = top + width, bottom = middle + width
                    let a = z[top], b = z[top + 1], c = z[top + 2]
                    let d = z[middle], f = z[middle + 2]
                    let g = z[bottom], h = z[bottom + 1], i = z[bottom + 2]
                    // `nan` in any of them: no shade at the edge of the heights.
                    let sum = a + b + c + d + f + g + h + i
                    guard !sum.isNaN else { continue }
                    let dx = Double((c + 2 * f + i) - (a + 2 * d + g)) / (8 * cell) * exaggeration
                    let dy = Double((g + 2 * h + i) - (a + 2 * b + c)) / (8 * cell) * exaggeration
                    let lit = (-dx * light.x - dy * light.y + light.z) / (dx * dx + dy * dy + 1).squareRoot()
                    let (tone, strength) = lit < flat
                        ? (shadow, min((flat - lit) / flat, 1))
                        : (highlight, min((lit - flat) / (1 - flat), 1))
                    let alpha = tone.alpha * strength * opacity
                    guard alpha >= 1.0 / 255 else { continue }
                    any = true
                    let pixel = (row * columns + column) * 4
                    pixels[pixel] = UInt8((tone.red * alpha * 255).rounded())
                    pixels[pixel + 1] = UInt8((tone.green * alpha * 255).rounded())
                    pixels[pixel + 2] = UInt8((tone.blue * alpha * 255).rounded())
                    pixels[pixel + 3] = UInt8((alpha * 255).rounded())
                }
            }
        }
        guard any else { return nil }
        return SceneShade(
            origin: ScreenPoint(x: samples.origin.x + samples.spacing, y: samples.origin.y + samples.spacing), spacing: samples.spacing,
            columns: columns, rows: rows, pixels: pixels)
    }

    private static func colour(_ colour: MapColor) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        (colour.red, colour.green, colour.blue, colour.alpha)
    }
}
