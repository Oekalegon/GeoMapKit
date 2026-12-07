import Foundation

/// Decides which redirects the downloader follows (question 69).
///
/// A redirect to `https` is followed. A redirect to `http` on the same host is followed over `https` instead: Geofabrik sends
/// its `-latest` files to the dated ones with an `http` address on its own host, and that host serves the same path over
/// `https`. A redirect to `http` on another host, or to any other scheme, is refused, so a download never leaves `https`.
enum RedirectPolicy {
    /// The request to follow for a redirect, or `nil` if it must be refused.
    ///
    /// - Parameters:
    ///   - request: The request the server redirected to; its headers are kept.
    ///   - origin: The address that answered with the redirect.
    static func follow(_ request: URLRequest, from origin: URL?) -> URLRequest? {
        guard let target = request.url, let secure = secureURL(for: target, from: origin) else { return nil }
        var followed = request
        followed.url = secure
        return followed
    }

    /// The `https` address to use for a redirect target, or `nil` if the target must be refused.
    static func secureURL(for target: URL, from origin: URL?) -> URL? {
        switch target.scheme?.lowercased() {
        case "https":
            return target
        case "http":
            // Only the same host, on the default port, so the upgrade asks the same server for the same file.
            guard let host = target.host?.lowercased(), host == origin?.host?.lowercased(),
                origin?.scheme?.lowercased() == "https", target.port == nil || target.port == 80,
                var parts = URLComponents(url: target, resolvingAgainstBaseURL: true)
            else { return nil }
            parts.scheme = "https"
            parts.port = nil
            return parts.url
        default:
            return nil
        }
    }
}
