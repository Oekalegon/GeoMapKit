import Foundation
import Regions

/// What a download of a map would take and where it comes from, shown before it starts.
public struct MapDownloadPlan: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// A ready-made map file on a server: small, quick.
        case hosted(HostedMap)
        /// Built on this phone from OpenStreetMap region files.
        case phoneBuild(PhoneBuildPlan)
    }

    public let area: MapArea
    public let source: Source
    /// The free space where the download goes, in bytes, or `nil` if unknown.
    public let availableBytes: Int64?

    /// - Parameters:
    ///   - area: The area the map is for.
    ///   - source: Where the map comes from.
    ///   - availableBytes: The free space in bytes; for a build on the phone, the plan's own figure is used when this is `nil`.
    public init(area: MapArea, source: Source, availableBytes: Int64? = nil) {
        self.area = area
        self.source = source
        if let availableBytes {
            self.availableBytes = availableBytes
        } else if case .phoneBuild(let plan) = source {
            self.availableBytes = plan.availableBytes
        } else {
            self.availableBytes = nil
        }
    }

    /// The bytes to download, or `nil` if not known.
    public var downloadBytes: Int64? {
        switch source {
        case .hosted(let map): map.bytes
        case .phoneBuild(let plan): plan.downloadBytes
        }
    }

    /// Whether the download fits in the free space with a margin (``SourceManager/spareBytes``), because the map and what it is made
    /// from are held at the same time. A size or a free space that is not known does not stop it.
    public var fits: Bool {
        guard let needed = downloadBytes, let available = availableBytes else { return true }
        return available >= needed + SourceManager.spareBytes
    }
}
