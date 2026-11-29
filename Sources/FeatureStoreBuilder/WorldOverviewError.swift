import Foundation

/// Why a world overview could not be made.
public enum WorldOverviewError: Error, Equatable, Sendable {
    /// A file the overview needs is not in the input folder.
    case missingFile(String)
    /// A file is not GeoJSON that the reader understands.
    case invalidFile(name: String, reason: String)
}

extension WorldOverviewError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingFile(let name): return "The file \(name) is not in the input folder."
        case .invalidFile(let name, let reason): return "The file \(name) is not valid GeoJSON: \(reason)."
        }
    }
}
