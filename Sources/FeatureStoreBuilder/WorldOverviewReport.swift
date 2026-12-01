/// What went into a world overview.
public struct WorldOverviewReport: Sendable, Equatable {
    /// The number of features read from each layer that was found, by file name.
    public var featuresRead: [String: Int] = [:]
    /// The number of features left out because they have no geometry or a geometry of a type that is not read.
    public var featuresSkipped = 0
    /// The layers that were not in the input folder (everything but the ocean is optional).
    public var missingFiles: [String] = []
    /// The number of cells with at least one feature.
    public var cells = 0
    /// The number of pieces written: a feature that crosses cells has one piece for each.
    public var pieces = 0
    /// The number of vertices written.
    public var vertices = 0
    /// The size of the file in bytes.
    public var bytes = 0
    /// The pieces written, by feature class name.
    public var piecesByClass: [String: Int] = [:]

    public init() {}
}
