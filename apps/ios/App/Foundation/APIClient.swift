import Foundation

struct APIClient: Sendable {
    enum Method: String, Sendable {
        case get = "GET"
        case post = "POST"
        case patch = "PATCH"
        case delete = "DELETE"
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let baseURL: URL
    private let transport: Transport

    init(baseURL: URL, transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }) throws {
        guard let parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parts.host?.isEmpty == false, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else {
            throw APIClientError.invalidAddress
        }
        self.baseURL = baseURL
        self.transport = transport
    }

    func send<Value: Decodable & Sendable>(
        _ method: Method,
        path: [String],
        query: [URLQueryItem] = [],
        body: Data? = nil,
        bearerToken: String? = nil,
        idempotencyKey: String? = nil
    ) async throws -> Value {
        let endpoint = path.reduce(baseURL) { $0.appending(path: $1, directoryHint: .notDirectory) }
        let url = query.isEmpty ? endpoint : endpoint.appending(queryItems: query)
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let bearerToken {
            guard ServiceEndpoint.allowsAccountTraffic(url) else { throw APIClientError.insecureCredentials }
            request.setValue("Bearer " + bearerToken, forHTTPHeaderField: "Authorization")
        }
        if let idempotencyKey {
            request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        }
        let (bytes, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse else { throw APIClientError.invalidResponse }

        let decoder = JSONDecoder()
        guard (200..<300).contains(http.statusCode) else {
            let error = try? decoder.decode(Envelope<EmptyData>.self, from: bytes)
            throw APIClientError.server(status: http.statusCode, code: error?.code,
                                        requestId: error?.requestId ?? http.value(forHTTPHeaderField: "X-Request-Id"))
        }
        let result = try decoder.decode(Envelope<Value>.self, from: bytes)
        guard result.code == 0 else {
            throw APIClientError.server(status: http.statusCode, code: result.code, requestId: result.requestId)
        }
        guard let value = result.data else { throw APIClientError.invalidResponse }
        return value
    }

    private struct Envelope<Value: Decodable>: Decodable {
        let code: Int
        let requestId: String
        let data: Value?
    }

    private struct EmptyData: Decodable {}
}

enum ServiceEndpoint {
    static let defaultAddress = "http://47.98.55.249"

    static func allowsAccountTraffic(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" || isDefaultHTTP(url)
    }

    static func isDefaultHTTP(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "http" && url.host == "47.98.55.249" && (url.port == nil || url.port == 80)
    }
}

enum APIClientError: Error {
    case invalidAddress
    case invalidResponse
    case insecureCredentials
    case server(status: Int, code: Int?, requestId: String?)
}
