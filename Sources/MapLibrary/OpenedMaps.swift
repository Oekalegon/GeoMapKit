import Foundation
import FeatureStore
import GeoCore

/// All maps of a library, open and shown as one (``MapLibrary/openAll()``). The maps are held open while this is, so keep it as
/// long as ``source`` is drawn.
public final class OpenedMaps: Sendable {
    /// A map that is in the library and could not be opened, or can't be shown with the others.
    public struct Failure: Equatable, Sendable, Identifiable {
        /// The id of the map's ``MapItem``.
        public let id: String
        /// Why, in words.
        public let message: String
    }

    /// The maps that are open, the most recently added first.
    public let maps: [OpenedMap]
    /// The maps that could not be opened or can't be shown with the others.
    public let failures: [Failure]
    /// The open maps as one source, or `nil` when none is open.
    public let source: CombinedSource?
    /// Names this selection of files: another one when a map was added, removed or replaced.
    public let key: String

    /// A map whose cell zoom doesn't fit the others (``CombinedSource/cellZoom(of:)``) is moved to ``failures``.
    init(maps opened: [OpenedMap], failures: [Failure], key: String) {
        let zoom = CombinedSource.cellZoom(of: opened.map(\.source))
        maps = opened.filter { $0.source.storageZoom == zoom }
        self.failures = failures + opened.filter { $0.source.storageZoom != zoom }.map {
            Failure(id: $0.id, message: "Its cells are of zoom \($0.source.storageZoom) and those of the other maps of zoom \(zoom), so it can't be shown with them.")
        }
        self.key = key
        source = maps.isEmpty ? nil : CombinedSource(maps.map { .init(source: $0.source, bounds: $0.bounds) })
    }

    /// The areas of the open maps that say what they cover.
    public var bounds: [BoundingBox] { maps.compactMap(\.bounds) }
}

extension MapLibrary {
    /// The ``OpenedMaps/key`` the library's maps have now, without opening them.
    public var allMapsKey: String {
        maps.map { "\($0.id)@\($0.date.timeIntervalSinceReferenceDate)" }.joined(separator: "|")
    }

    /// Opens every map, to show them as one. Where two cover the same place, the one added more recently is preferred. A map that
    /// can't be opened, or whose cell zoom doesn't fit the others, is left out and listed in ``OpenedMaps/failures``.
    public func openAll() -> OpenedMaps {
        var opened: [OpenedMap] = []
        var failures: [OpenedMaps.Failure] = []
        for item in maps.sorted(by: { ($0.date, $1.id) > ($1.date, $0.id) }) {
            do {
                opened.append(try open(item))
            } catch {
                failures.append(.init(id: item.id, message: error.localizedDescription))
            }
        }
        return OpenedMaps(maps: opened, failures: failures, key: allMapsKey)
    }
}
