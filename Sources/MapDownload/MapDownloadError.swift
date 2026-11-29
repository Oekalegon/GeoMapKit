import Foundation

/// Why a map could not be downloaded or built, worded for the person using the app.
public enum MapDownloadError: Error, Equatable, LocalizedError {
    /// The area is too big for the phone to build, and no ready-made map covers it. The number is its longest side in kilometres.
    case areaTooLarge(Int)
    /// No source file covers the area (the open sea, a pole).
    case noSourceCoversArea
    /// The disk has too little room, in bytes.
    case notEnoughSpace(needed: Int64, available: Int64)
    /// The downloaded file is not a map.
    case notAMap(String)
    /// The build finished with nothing in it.
    case emptyResult
    /// The file that arrived is not the size the server's index said it would be (the connection broke, or the index is out of date).
    case incompleteDownload(name: String, expected: Int64, received: Int64)

    public var errorDescription: String? {
        switch self {
        case .areaTooLarge(let kilometres):
            "That area is \(kilometres) km across, too big to build on the phone. A ready-made map is needed for a route this long."
        case .noSourceCoversArea: "There is no map data for this area."
        case .notEnoughSpace(let needed, let available):
            "There is not enough room: \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) is needed and "
                + "\(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) is free."
        case .notAMap(let name): "\(name) was downloaded but it is not a map."
        case .emptyResult: "The map came out empty. Try a bigger area."
        case .incompleteDownload(let name, _, _): "\(name) did not arrive whole. Try again."
        }
    }
}
