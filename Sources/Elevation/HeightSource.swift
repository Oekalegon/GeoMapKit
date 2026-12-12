import GeoCore

/// Where a map gets its heights from, for hill shading and contour lines (IOS-165).
///
/// A map asks once for each frame it draws, off the main thread, so an implementation must be safe to call from any thread
/// and should keep the grids it read: an app's height grids are files, one per map block.
public protocol HeightSource: Sendable {
    /// The grids that cover any part of `box`, at least as fine as asked.
    ///
    /// - Parameters:
    ///   - box: The area of the frame.
    ///   - reduction: How many grid steps the map needs per sample, a power of two (1 when zoomed in). A grid with fewer rows and
    ///     columns, such as ``HeightGrid/reduced(by:)`` gives, is drawn the same and takes far less memory when zoomed out.
    /// - Returns: The grids, in the order to ask them (the first that covers a place gives its height). Empty where there are none.
    func grids(covering box: BoundingBox, reduction: Int) -> [HeightGrid]
}

extension HeightGrids: HeightSource {
    /// The grids that overlap `box`, reduced as asked. Reducing is done on every call: this is for a few grids and for tests; an app
    /// with many keeps what it reduced.
    public func grids(covering box: BoundingBox, reduction: Int) -> [HeightGrid] {
        grids.filter { $0.box.intersects(box) }.map { reduction > 1 ? $0.reduced(by: reduction) : $0 }
    }
}

