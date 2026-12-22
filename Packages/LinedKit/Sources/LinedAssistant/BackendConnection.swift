import Foundation

/// Where the backend is and the token that opens it.
///
/// Both travel in one access link, `https://backend.example.com/#token`, which the backend's account
/// command prints.
public struct BackendConnection: Equatable, Sendable {
    public let baseURL: URL
    let token: String

    /// - Returns: `nil` when the text is no access link. The connection has to be encrypted, except to
    ///   a backend on the same machine during development.
    public init?(accessLink: String) {
        guard var components = URLComponents(string: accessLink.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host, !host.isEmpty,
              components.scheme == "https" || components.scheme == "http" && ["127.0.0.1", "localhost"].contains(host),
              let token = components.fragment, !token.isEmpty,
              token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        components.fragment = nil
        components.query = nil
        guard let baseURL = components.url else { return nil }
        self.baseURL = baseURL
        self.token = token
    }

    public var accessLink: String { "\(baseURL.absoluteString)#\(token)" }

    func request(_ path: String) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }
}
