import Foundation

/// An error of the network side of the source data manager.
public enum DownloadError: Error, Equatable, Sendable {
    /// The server answered with a status that is neither success nor, for a conditional question, "not modified".
    case httpStatus(Int, URL)
    /// A redirect led to an address that is not `https`; it is not followed. The one exception is an `http` address on the same
    /// host as the `https` address that redirected, without a port of its own (80 counts as none): it is followed over `https`
    /// instead, as Geofabrik's `Location` headers use `http`. So this is thrown for `http` on another host or on another port,
    /// and for any other scheme.
    case insecureRedirect(URL)
    /// The response is not an HTTP response.
    case notHTTP
    /// A partial answer starts somewhere other than where the download asked for. The text is the `Content-Range` header.
    case unexpectedRange(String)
}

extension DownloadError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .httpStatus(let status, let url): "The server answered \(status) for \(url.absoluteString)."
        case .insecureRedirect(let url): "The server redirected to \(url.absoluteString), which is not https; it was not followed."
        case .notHTTP: "The answer was not an HTTP response."
        case .unexpectedRange(let range): "The server sent a part of the file that does not continue the one held (Content-Range: \(range))."
        }
    }
}
