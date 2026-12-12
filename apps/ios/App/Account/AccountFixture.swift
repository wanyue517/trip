#if DEBUG
import Foundation

enum AccountFixture {
    static let password = "examplepassword"
    private static let preferences = Preferences()

    static var id: UUID? {
        ProcessInfo.processInfo.environment["TRIP_AUTH_FIXTURE_ID"].flatMap(UUID.init(uuidString:))
    }

    static func exchange(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw APIClientError.invalidResponse }
        let user = AccountProfile(id: "42", username: "traveler", displayName: "测试旅客")
        switch (request.httpMethod, url.path) {
        case ("POST", "/api/v1/auth/login"), ("POST", "/api/v1/auth/register"):
            guard let data = request.httpBody,
                  let form = try? JSONDecoder().decode(LoginForm.self, from: data),
                  form.username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "traveler",
                  form.password == password else {
                return try response(url, status: 400, data: Optional<AccountProfile>.none)
            }
            if url.path.hasSuffix("/register"), form.inviteCode != "sampleinvite" {
                return try response(url, status: 403, data: Optional<AccountProfile>.none)
            }
            let credentials = FixtureCredentials(accessToken: "fixture-expired-access",
                                                 refreshToken: "fixture-first-refresh", user: user)
            return try response(url, status: url.path.hasSuffix("/register") ? 201 : 200, data: credentials)
        case ("GET", "/api/v1/users/me"):
            let data = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access" ? user : nil
            return try response(url, status: data == nil ? 401 : 200, data: data)
        case ("GET", "/api/v1/users/me/preferences"), ("PATCH", "/api/v1/users/me/preferences"):
            return try await preferenceResponse(request, url: url)
        case ("GET", "/api/v1/ai/conversations"):
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access"
            let page = ConversationPage(list: [
                TravelConversation(id: "81", title: "周末旅行测试", updatedAt: "2027-01-12T00:00:00Z"),
            ], nextCursor: nil)
            return try response(url, status: authorized ? 200 : 401, data: authorized ? page : nil)
        case ("GET", "/api/v1/trips"):
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access"
            let page = ConversationPage<String>(list: [], nextCursor: nil)
            return try response(url, status: authorized ? 200 : 401, data: authorized ? page : nil)
        case ("GET", "/api/v1/ai/conversations/81/messages"):
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access"
            let page = ConversationPage<TravelMessage>(list: [], nextCursor: nil)
            return try response(url, status: authorized ? 200 : 401, data: authorized ? page : nil)
        case ("GET", "/api/v1/ai/conversations/81/intent"):
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access"
            let data: [String: String?] = ["intent": nil]
            return try response(url, status: authorized ? 200 : 401, data: authorized ? data : nil)
        case ("POST", "/api/v1/ai/conversations/81/guide"):
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access"
            let reply = TravelMessage(id: "900", role: "assistant", content: "你打算从哪里出发？",
                                      createdAt: "2027-01-12T00:00:00Z")
            let data = FixtureGuide(state: "ASKING", reply: reply)
            return try response(url, status: authorized ? 200 : 401, data: authorized ? data : nil)
        case ("POST", "/api/v1/ai/conversations"):
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access"
            guard authorized else { return try response(url, status: 401, data: Optional<TravelConversation>.none) }
            guard let body = request.httpBody,
                  let input = try? JSONDecoder().decode(NewConversationFixture.self, from: body),
                  !input.firstMessage.isEmpty, request.value(forHTTPHeaderField: "Idempotency-Key") != nil else {
                return try response(url, status: 400, data: Optional<TravelConversation>.none)
            }
            return try response(url, status: 201,
                data: TravelConversation(id: "81", title: input.title, updatedAt: "2027-01-12T00:00:00Z"))
        case ("POST", "/api/v1/auth/token/refresh"):
            guard let data = request.httpBody,
                  let form = try? JSONDecoder().decode(RefreshForm.self, from: data),
                  form.refreshToken == "fixture-first-refresh" else {
                return try response(url, status: 401, data: Optional<AccountProfile>.none)
            }
            return try response(url, status: 200, data: FixtureCredentials(accessToken: "fixture-renewed-access",
                                                                          refreshToken: "fixture-next-refresh", user: user))
        case ("POST", "/api/v1/auth/logout"):
            let authorized = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access"
            return try response(url, status: authorized ? 200 : 401, data: authorized ? ["revoked": true] : nil)
        default:
            return try response(url, status: 404, data: Optional<AccountProfile>.none)
        }
    }

    private struct NewConversationFixture: Decodable {
        let title: String
        let firstMessage: String
    }

    private struct FixtureGuide: Encodable {
        let state: String
        let reply: TravelMessage
    }

    private static func preferenceResponse(_ request: URLRequest, url: URL) async throws -> (Data, URLResponse) {
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-renewed-access" else {
            return try response(url, status: 401, data: Optional<TravelPreferences>.none)
        }
        if request.httpMethod == "GET" {
            return try await response(url, status: 200, data: preferences.value)
        }
        guard let body = request.httpBody,
              let patch = try? JSONDecoder().decode(TravelPreferences.Patch.self, from: body) else {
            return try response(url, status: 400, data: Optional<TravelPreferences>.none)
        }
        return try await response(url, status: 200, data: preferences.update(patch))
    }

    private actor Preferences {
        private(set) var value = TravelPreferences.defaults

        func update(_ patch: TravelPreferences.Patch) -> TravelPreferences {
            value.homeCity = patch.homeCity ?? value.homeCity
            value.budget = patch.budget ?? value.budget
            value.excludedTransport = patch.excludedTransport ?? value.excludedTransport
            value.pace = patch.pace ?? value.pace
            return value
        }
    }

    private static func response<Value: Encodable>(_ url: URL, status: Int, data: Value?) throws -> (Data, URLResponse) {
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw APIClientError.invalidResponse
        }
        return (try JSONEncoder().encode(FixtureEnvelope(code: status < 400 ? 0 : status, message: "fixture",
                                                        requestId: "fixture-request", data: data)), response)
    }

    private struct LoginForm: Decodable { let username: String; let password: String; let inviteCode: String? }
    private struct RefreshForm: Decodable { let refreshToken: String }
    private struct FixtureCredentials: Encodable {
        let accessToken: String
        let refreshToken: String
        let user: AccountProfile
    }
    private struct FixtureEnvelope<Value: Encodable>: Encodable {
        let code: Int
        let message: String
        let requestId: String
        let data: Value?
    }
}
#endif
