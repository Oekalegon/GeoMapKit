import GeoCore
import MapRender
import SwiftUI

/// What a tap or click on a map does: it is given the coordinate under it (IOS-161). Set for the maps below a view with
/// `View.onMapTap(perform:)`.
public struct MapTapAction: Sendable {
    let perform: @MainActor @Sendable (Coordinate) -> Void

    /// Creates an action.
    public init(_ perform: @escaping @MainActor @Sendable (Coordinate) -> Void) {
        self.perform = perform
    }
}

/// Overlays drawn over the map with every frame the view shows, not into its cached image (IOS-161): for what changes while
/// the user works on it, such as a line being drawn or edited, and should follow at once. Set for the maps below a view with
/// `View.mapLiveOverlays(_:)`.
///
/// They are drawn over the labels, for the current viewport, while panning and zooming too, so they cost a drawing of their
/// items per frame: keep them few and small (a line of some hundreds of points and its markers), and give what changes rarely
/// to the map's own `overlays`.
public struct MapLiveOverlays: Sendable {
    let overlays: [any MapOverlay]

    /// Creates the overlays, drawn in their order.
    public init(_ overlays: [any MapOverlay]) {
        self.overlays = overlays
    }

    /// No live overlays: what a map has without `View.mapLiveOverlays(_:)`.
    public static let none = MapLiveOverlays([])

    /// The items to draw for `viewport`, the view's own (not a frame's with its margin), in drawing order.
    func items(for viewport: MapViewport) -> [OverlayItem] {
        overlays.flatMap { $0.items(for: viewport) }
    }
}

private struct MapTapActionKey: EnvironmentKey {
    static let defaultValue: MapTapAction? = nil
}

private struct MapLiveOverlaysKey: EnvironmentKey {
    static let defaultValue = MapLiveOverlays.none
}

extension EnvironmentValues {
    /// What a tap or click on the maps below this view does; `nil` when it does nothing.
    public var mapTapAction: MapTapAction? {
        get { self[MapTapActionKey.self] }
        set { self[MapTapActionKey.self] = newValue }
    }

    /// The overlays the maps below this view draw with every frame.
    public var mapLiveOverlays: MapLiveOverlays {
        get { self[MapLiveOverlaysKey.self] }
        set { self[MapLiveOverlaysKey.self] = newValue }
    }
}

extension View {
    /// Gives a tap (iOS, iPadOS, watchOS) or click (macOS) on the maps below this view to `action`, with the coordinate under
    /// it. A drag still pans: only a tap that doesn't move is given. The compass keeps its own tap.
    ///
    /// - Parameter action: Called on the main actor with the tapped coordinate, its longitude wrapped into -180...180.
    public func onMapTap(perform action: @escaping @MainActor @Sendable (Coordinate) -> Void) -> some View {
        environment(\.mapTapAction, MapTapAction(action))
    }

    /// Draws `overlays` over the maps below this view with every frame, so that a change shows at once, and they move with
    /// the map while it is panned or zoomed; see ``MapLiveOverlays``.
    public func mapLiveOverlays(_ overlays: [any MapOverlay]) -> some View {
        environment(\.mapLiveOverlays, MapLiveOverlays(overlays))
    }
}

/// The live overlays over the map: drawn by the map's own renderer, for the current viewport.
struct MapLiveLayer: View {
    let overlays: MapLiveOverlays
    let viewport: MapViewport

    var body: some View {
        let items = overlays.items(for: viewport)
        if !items.isEmpty {
            Canvas { context, _ in
                context.withCGContext { CoreGraphicsRenderer().drawOverlays(items, in: $0) }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
