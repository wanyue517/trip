import Foundation

struct AccountProfile: Codable, Equatable, Sendable {
    let id: String
    let username: String
    let displayName: String
}

struct AccountCredentials: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
    let user: AccountProfile

    var tokens: SessionTokens { SessionTokens(accessToken: accessToken, refreshToken: refreshToken) }
}

struct AccountAPI: Sendable {
    let origin: String
    private let client: APIClient

    init(address: String, transport: APIClient.Transport? = nil) throws {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: input),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/", parts.port != 0 else {
            throw APIClientError.invalidAddress
        }
        parts.scheme = "https"
        parts.host = host.lowercased()
        parts.path = ""
        if parts.port == 443 { parts.port = nil }
        guard let url = parts.url else { throw APIClientError.invalidAddress }
        origin = url.absoluteString
        client = try APIClient(baseURL: url, transport: transport ?? Self.exchange)
    }

    func signIn(username: String, password: String, invitation: String?) async throws -> AccountCredentials {
        let form = SignInBody(username: username, password: password, inviteCode: invitation)
        return try await client.send(.post, path: ["api", "v1", "auth", invitation == nil ? "login" : "register"],
                                     body: JSONEncoder().encode(form))
    }

    func profile(using accessToken: String) async throws -> AccountProfile {
        try await client.send(.get, path: ["api", "v1", "users", "me"], bearerToken: accessToken)
    }

    func preferences(using accessToken: String, patch: TravelPreferences.Patch?) async throws -> TravelPreferences {
        let body = try patch.map { try JSONEncoder().encode($0) }
        return try await client.send(patch == nil ? .get : .patch,
                                     path: ["api", "v1", "users", "me", "preferences"],
                                     body: body, bearerToken: accessToken)
    }

    func rotate(_ refreshToken: String) async throws -> AccountCredentials {
        try await client.send(.post, path: ["api", "v1", "auth", "token", "refresh"],
                              body: JSONEncoder().encode(RefreshBody(refreshToken: refreshToken)))
    }

    func logout(using accessToken: String) async throws {
        let result: LogoutResult = try await client.send(
            .post, path: ["api", "v1", "auth", "logout"], bearerToken: accessToken
        )
        guard result.revoked else { throw APIClientError.invalidResponse }
    }

    private struct SignInBody: Encodable {
        let username: String
        let password: String
        let inviteCode: String?
    }

    private struct RefreshBody: Encodable { let refreshToken: String }
    private struct LogoutResult: Decodable { let revoked: Bool }

    private static let session = URLSession(configuration: .ephemeral, delegate: RefuseRedirects(), delegateQueue: nil)

    private static func exchange(_ request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
