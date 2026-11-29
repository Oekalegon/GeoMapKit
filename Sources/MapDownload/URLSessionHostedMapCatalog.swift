import Foundation

/// The catalog on a server: reads its index file and picks from it.
public struct URLSessionHostedMapCatalog: HostedMapCatalog {
    /// The largest index that is read, in bytes. An index of thousands of maps is well under this.
    public static let maximumIndexBytes = 5_000_000

    private let indexURL: URL?
    private let userAgent: String

    /// - Parameters:
    ///   - indexURL: The address of the server's `index.json`, or `nil` when there is no server: nothing is asked then.
    ///   - userAgent: Names the app to the server; an app passes its own name.
    public init(indexURL: URL?, userAgent: String) {
        self.indexURL = indexURL
        self.userAgent = userAgent
    }

    public func map(covering area: MapArea) async throws -> HostedMap? {
        guard let indexURL else { return nil }
        var request = URLRequest(url: indexURL, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= Self.maximumIndexBytes else { throw URLError(.badServerResponse) }
        return try HostedMapIndex.decode(data).map(covering: area)
    }
}
