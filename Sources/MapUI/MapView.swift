import FeatureStore
import GeoCore
import MapRender
import MapStyle
import SwiftUI

/// A map from a feature store (one file, or a set of block files), with pan, zoom and rotation.
///
/// The view draws the map into an image that is a little larger than the view and shows that image moved and scaled
/// while the user pans or zooms. A new image is drawn only when the view has moved far from the image's centre (half the
/// margin, so the next one is ready before the edge shows), when a gesture ends after the zoom changed, when the old
/// image no longer covers the view, or when the style or store changes. That
/// keeps the work, and on the Watch the battery use, bounded: nothing is redrawn on a timer.
///
/// Gestures: drag to pan; on iOS, iPadOS and macOS pinch to zoom and twist two fingers to turn the map; on watchOS the
/// Digital Crown zooms and a drag pans. A compass appears in the corner of a turned map, and a tap on it turns the map back
/// to north. The bearing is a binding too, so an app can set it (heading up on the Watch); the view draws a new frame when it
/// differs by more than a degree from the drawn one, so an app that follows a compass should filter it itself.
/// To show another store, give the view a new identity (`.id(...)`); a changed `style` is picked up by itself.
/// On the Mac the scroll wheel zooms about the pointer, and a two-finger scroll on a trackpad pans.
///
/// Overlays (a route, tracks, markers: see ``MapOverlay``) are drawn into the same image, over the map features and under the labels, so
/// they are for what changes rarely; a change of the list of overlay ids draws a new image, and the old one stays on screen until then.
/// What changes while the user works on it, such as a line being drawn, goes in the live overlays instead (`View.mapLiveOverlays(_:)`),
/// drawn over the image with every frame. A tap or click can be given its coordinate with `View.onMapTap(perform:)`, for drawing
/// on the map (IOS-161). The land can be shaded and contour lines drawn from heights, as the style says, with `View.mapTerrain(_:)`
/// (IOS-165); they are part of the cached image.
///
/// The data credit is drawn over the map, in the corner of the view, as the style's `attribution` setting says.
///
/// A scale ruler can be shown in the lower left corner on iOS, iPadOS and macOS (``ScaleRulerSettings``, set with
/// `View.mapScaleRuler(_:)`): always, only while the map is moved and shortly after, or never (the default). The Watch has none.
public struct MapView: View {
    private let source: any CellSource
    private let style: MapStyle
    private let overlays: [any MapOverlay]
    @Binding private var center: Coordinate
    @Binding private var zoom: Double
    @Binding private var bearing: Double

    @State private var model: MapModel
    @State private var dragStart: MapViewport?
    @State private var pinchStart: Double?
    @State private var rotationStart: Double?
    @State private var interacting = false
    #if os(macOS)
    @State private var scrollEnd: Task<Void, Never>?
    #endif
    #if os(watchOS)
    @State private var crownZoom = 0.0
    #endif
    @Environment(\.displayScale) private var displayScale
    @Environment(\.mapScaleRuler) private var scaleRuler
    @Environment(\.mapTapAction) private var tapAction
    @Environment(\.mapLiveOverlays) private var liveOverlays
    @Environment(\.mapTerrain) private var terrain
    #if !os(watchOS)
    /// When a ruler that shows after moving is on screen; it follows the changes of the map (see ``ScaleRulerVisibility``).
    @State private var ruler = ScaleRulerPresenter()
    #endif

    /// The lowest and highest zoom a gesture can reach.
    public static let zoomRange: ClosedRange<Double> = 2...20

    /// Creates a map view.
    ///
    /// - Parameters:
    ///   - file: The store to draw. Read-only; the view never writes.
    ///   - style: The style. Changing it draws a new image.
    ///   - center: The coordinate in the middle of the view. The view changes it when the user pans.
    ///   - zoom: The fractional zoom level (256-point tiles). The view changes it when the user zooms.
    ///   - overlays: What is drawn over the map features and under the labels (see ``MapOverlay``).
    public init(
        file: FeatureStoreFile, style: MapStyle = .standard, center: Binding<Coordinate>, zoom: Binding<Double>,
        overlays: [any MapOverlay] = []
    ) {
        self.init(source: file, style: style, center: center, zoom: zoom, bearing: .constant(0), overlays: overlays)
    }

    /// Creates a map view that can be turned, from one store file.
    ///
    /// - Parameters:
    ///   - file: The store to draw. Read-only; the view never writes.
    ///   - style: The style. Changing it draws a new image.
    ///   - center: The coordinate in the middle of the view. The view changes it when the user pans.
    ///   - zoom: The fractional zoom level (256-point tiles). The view changes it when the user zooms.
    ///   - bearing: The compass direction at the top of the view, in degrees clockwise from north (0 is north up).
    public init(
        file: FeatureStoreFile, style: MapStyle = .standard, center: Binding<Coordinate>, zoom: Binding<Double>,
        bearing: Binding<Double>, overlays: [any MapOverlay] = []
    ) {
        self.init(source: file, style: style, center: center, zoom: zoom, bearing: bearing, overlays: overlays)
    }

    /// Creates a map view that can be turned, from a store: one file, or a set of block files (a `StoreSet`).
    ///
    /// - Parameters:
    ///   - source: The store to draw. Read-only; the view never writes. A set opens its block files when the view first needs
    ///     them, and a damaged or missing block shows as the error text (over the map when a frame is already on screen).
    ///     The view reads the store once, when it is created: to show another store, give the view a new identity
    ///     (`.id(…)`); only a change of style is picked up.
    ///   - style: The style. Changing it draws a new image.
    ///   - center: The coordinate in the middle of the view. The view changes it when the user pans.
    ///   - zoom: The fractional zoom level (256-point tiles). The view changes it when the user zooms.
    ///   - bearing: The compass direction at the top of the view, in degrees clockwise from north (0 is north up). The view
    ///     changes it when the user turns the map; labels stay upright at every bearing.
    ///   - overlays: What is drawn over the map features and under the labels (see ``MapOverlay``): routes, tracks, markers. They
    ///     are part of the cached image, so they are for what changes rarely; a change of the list of ids draws a new image, and the
    ///     old one stays on screen until it is ready.
    public init(
        source: any CellSource, style: MapStyle = .standard, center: Binding<Coordinate>, zoom: Binding<Double>,
        bearing: Binding<Double>, overlays: [any MapOverlay] = []
    ) {
        self.source = source
        self.style = style
        self.overlays = overlays
        _center = center
        _zoom = zoom
        _bearing = bearing
        _model = State(initialValue: MapModel(source: source, style: style, overlays: overlays))
    }

    public var body: some View {
        GeometryReader { geometry in
            let viewport = MapViewport(
                center: center, zoom: zoom, width: geometry.size.width, height: geometry.size.height, bearing: bearing)
            ZStack {
                Color(style.background)
                if let frame = model.frame {
                    let plan = MapFramePlan(frame: frame.viewport, requested: viewport)
                    Image(decorative: frame.image, scale: frame.scale)
                        .resizable()
                        .frame(width: plan.width, height: plan.height)
                        .rotationEffect(.degrees(plan.rotation))
                        .position(x: plan.centre.x, y: plan.centre.y)
                } else if let message = model.errorDescription {
                    Text(message).font(.footnote).multilineTextAlignment(.center).padding()
                }
            }
            .overlay(alignment: .top) {
                // A failed draw while a frame is on screen (a block that is missing or damaged) must not go unnoticed: the old
                // frame would otherwise stay, moved and scaled, as if it were the map.
                if model.frame != nil, let message = model.errorDescription {
                    Text(message).font(.footnote).multilineTextAlignment(.center)
                        .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)).padding(8)
                }
            }
            // Over the image and its labels, for the viewport of this moment: a line being edited follows the map and every change.
            .overlay { MapLiveLayer(overlays: liveOverlays, viewport: viewport) }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .overlay(alignment: .bottomTrailing) { attributionLabel }
            #if !os(watchOS)
            .overlay(alignment: .topTrailing) { compass }
            .overlay(alignment: .bottomLeading) { rulerLabel(for: viewport) }
            .animation(.easeInOut(duration: 0.25), value: ruler.isShown)
            #endif
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel("Map")
            .gesture(pan(in: geometry.size))
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                tapAction?.perform(Self.coordinate(at: tap.location, in: viewport))
            })
            #if !os(watchOS)
            .gesture(pinch())
            .simultaneousGesture(rotate())
            #if os(macOS)
            .background(ScrollWheelMonitor { scroll in handle(scroll, in: geometry.size) })
            #endif
            #else
            .focusable()
            .digitalCrownRotation(
                $crownZoom, from: 0, through: Self.zoomRange.upperBound - Self.zoomRange.lowerBound, by: 0.1,
                sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            .onChange(of: crownZoom) { _, value in zoom = Self.zoomRange.lowerBound + value }
            .onChange(of: zoom) { _, value in
                // Keep the Crown in step when the app sets the zoom itself.
                let wanted = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound) - Self.zoomRange.lowerBound
                if abs(wanted - crownZoom) > 0.05 { crownZoom = wanted }
            }
            .onAppear { crownZoom = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound) - Self.zoomRange.lowerBound }
            #endif
            .onChange(of: viewport) { _, new in
                model.request(viewport: new, scale: displayScale, interacting: interacting)
                #if !os(watchOS)
                ruler.changed(visibility: scaleRuler.visibility, moving: interacting)
                #endif
            }
            .onChange(of: interacting) { _, now in
                if !now { model.request(viewport: viewport, scale: displayScale, interacting: false) }
                #if !os(watchOS)
                ruler.changed(visibility: scaleRuler.visibility, moving: now)
                #endif
            }
            #if !os(watchOS)
            .onDisappear { ruler.cancel() }
            #endif
            .onChange(of: style) { _, new in
                model.update(source: source, style: new)
                model.request(viewport: viewport, scale: displayScale, interacting: false)
            }
            .onChange(of: overlays.map(\.overlayID)) { _, _ in
                model.update(overlays: overlays)
                model.request(viewport: viewport, scale: displayScale, interacting: false)
            }
            .onChange(of: terrain) { _, new in
                model.update(terrain: new)
                model.request(viewport: viewport, scale: displayScale, interacting: false)
            }
            .task {
                model.update(terrain: terrain)
                model.request(viewport: viewport, scale: displayScale, interacting: false)
            }
        }
    }

    private func pan(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                interacting = true
                let start = dragStart ?? MapViewport(center: center, zoom: zoom, width: size.width, height: size.height, bearing: bearing)
                dragStart = start
                center = Self.normalized(
                    start.coordinate(
                        at: ScreenPoint(x: size.width / 2 - value.translation.width, y: size.height / 2 - value.translation.height)))
            }
            .onEnded { _ in
                dragStart = nil
                updateInteracting()
            }
    }

    /// The coordinate under a point of the view, as a tap gives it: wrapped like a panned centre.
    static func coordinate(at point: CGPoint, in viewport: MapViewport) -> Coordinate {
        normalized(viewport.coordinate(at: ScreenPoint(x: point.x, y: point.y)))
    }

    /// Keeps a panned centre valid: the latitude stays within the Web Mercator limit, and a longitude past ±180° wraps.
    static func normalized(_ coordinate: Coordinate) -> Coordinate {
        let limit = TileID.maximumLatitude
        var longitude = (coordinate.longitude + 180).truncatingRemainder(dividingBy: 360)
        if longitude < 0 { longitude += 360 }
        return Coordinate(latitude: min(max(coordinate.latitude, -limit), limit), longitude: longitude - 180)
    }

    #if os(macOS)
    /// A scroll wheel zooms about the pointer, a trackpad scroll pans. The frame is redrawn a moment after the last event.
    private func handle(_ scroll: ScrollWheelMonitor.Scroll, in size: CGSize) {
        let viewport = MapViewport(center: center, zoom: zoom, width: size.width, height: size.height, bearing: bearing)
        interacting = true
        if scroll.precise {
            center = Self.normalized(MapScroll.panned(viewport, dx: scroll.dx, dy: scroll.dy))
        } else {
            let result = MapScroll.zoomed(viewport, at: scroll.pointer, delta: scroll.dy, in: Self.zoomRange)
            center = Self.normalized(result.center)
            zoom = result.zoom
        }
        scrollEnd?.cancel()
        scrollEnd = Task {
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { updateInteracting() }
        }
    }
    #endif

    #if !os(watchOS)
    private func pinch() -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                interacting = true
                let start = pinchStart ?? zoom
                pinchStart = start
                zoom = min(max(start + log2(max(value.magnification, 0.01)), Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
            }
            .onEnded { _ in
                pinchStart = nil
                updateInteracting()
            }
    }

    /// Two fingers twisting turn the map with them: the map follows the fingers, so a clockwise twist turns the map clockwise,
    /// which lowers the bearing.
    private func rotate() -> some Gesture {
        RotateGesture()
            .onChanged { value in
                interacting = true
                let start = rotationStart ?? bearing
                rotationStart = start
                bearing = Self.wrapped(start - value.rotation.degrees)
            }
            .onEnded { _ in
                rotationStart = nil
                updateInteracting()
            }
    }

    /// The compass: an arrow that points to north on the turned map. A tap turns the map back to north up.
    @ViewBuilder private var compass: some View {
        if bearing != 0 {
            Button {
                bearing = 0
            } label: {
                Image(systemName: "location.north.fill")
                    .rotationEffect(.degrees(-bearing))
                    .padding(8)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .accessibilityLabel("Compass")
            .accessibilityHint("Turns the map back to north up")
        }
    }
    #endif

    #if !os(watchOS)
    /// The scale ruler in the corner, or nothing when the settings hide it, or it is not its time, or no distance fits.
    @ViewBuilder private func rulerLabel(for viewport: MapViewport) -> some View {
        let shown = scaleRuler.visibility == .always || (scaleRuler.visibility != .hidden && ruler.isShown)
        if shown, let scale = ScaleRuler.make(in: viewport, maximumWidth: scaleRuler.maximumWidth, units: scaleRuler.units) {
            ScaleRulerView(ruler: scale).padding(6).transition(.opacity)
        }
    }
    #endif

    /// Sets `interacting` from the gestures that are still going on, so that the end of one gesture does not end the others.
    private func updateInteracting() {
        interacting = dragStart != nil || pinchStart != nil || rotationStart != nil
    }

    /// A bearing wrapped into 0..<360.
    static func wrapped(_ bearing: Double) -> Double {
        var value = bearing.truncatingRemainder(dividingBy: 360)
        if value < 0 { value += 360 }
        return value >= 360 ? 0 : value
    }

    /// The data credit in the corner of the view, or nothing when the style hides it (the app then shows it elsewhere).
    @ViewBuilder private var attributionLabel: some View {
        if let text = style.attribution.text(for: source.attribution) {
            Text(text)
                .font(.system(size: 8))
                .foregroundStyle(Color.black.opacity(0.8))
                .padding(.horizontal, 3)
                .background(Color.white.opacity(0.7))
                .allowsHitTesting(false)
                .accessibilityLabel(source.attribution)
        }
    }
}

extension Color {
    /// The colour of a ``MapColor``.
    init(_ color: MapColor) {
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}
