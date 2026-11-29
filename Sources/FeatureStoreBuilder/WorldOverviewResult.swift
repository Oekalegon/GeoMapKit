import Foundation

/// A world overview as a store file, with what went into it.
public struct WorldOverviewResult: Sendable {
    /// The store file.
    public let data: Data
    /// What was read and written.
    public let report: WorldOverviewReport
}
