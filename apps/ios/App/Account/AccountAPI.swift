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
              let scheme = parts.scheme?.lowercased(), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/", parts.port.map({ (1...65535).contains($0) }) ?? true else {
            throw APIClientError.invalidAddress
        }
        parts.scheme = scheme
        parts.host = host.lowercased()
        parts.path = ""
        if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) { parts.port = nil }
        guard let url = parts.url, ServiceEndpoint.allowsAccountTraffic(url) else { throw APIClientError.invalidAddress }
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

    func conversations(using accessToken: String, cursor: String?) async throws -> ConversationPage<TravelConversation> {
        try await client.send(.get, path: ["api", "v1", "ai", "conversations"], query: pagination(cursor),
                              bearerToken: accessToken)
    }

    func createConversation(title: String, firstMessage: String, requestID: UUID,
                            using accessToken: String) async throws -> TravelConversation {
        try await writeConversation(path: ["api", "v1", "ai", "conversations"],
                                    body: NewConversation(title: title, firstMessage: firstMessage),
                                    using: accessToken, requestID: requestID)
    }

    func sendMessage(conversationID: String, content: String, messageID: UUID,
                     using accessToken: String) async throws -> TravelMessage {
        try await writeConversation(path: ["api", "v1", "ai", "conversations", conversationID, "messages"],
                                    body: NewMessage(clientMessageId: messageID, content: content), using: accessToken)
    }

    private func writeConversation<Body: Encodable, Output: Decodable & Sendable>(
        path: [String], body: Body, using accessToken: String, requestID: UUID? = nil
    ) async throws -> Output {
        do {
            return try await client.send(.post, path: path, body: JSONEncoder().encode(body),
                                         bearerToken: accessToken, idempotencyKey: requestID?.uuidString)
        } catch APIClientError.server(status: 400, code: _, requestId: _) {
            throw ConversationWriteError.invalid
        } catch APIClientError.server(status: 409, code: _, requestId: _) {
            throw ConversationWriteError.conflict
        }
    }

    func messages(conversationID: String, using accessToken: String,
                  cursor: String?) async throws -> ConversationPage<TravelMessage> {
        try await client.send(.get, path: ["api", "v1", "ai", "conversations", conversationID, "messages"],
                              query: pagination(cursor), bearerToken: accessToken)
    }

    func currentIntent(conversationID: String, using accessToken: String) async throws -> CurrentTravelIntent {
        try await client.send(.get, path: ["api", "v1", "ai", "conversations", conversationID, "intent"],
                              bearerToken: accessToken)
    }

    func guideConversation(conversationID: String, messageID: String?, timeZone: String,
                           using accessToken: String) async throws -> ConversationGuideTurn {
        let body = GuideRequest(messageId: messageID, timeZone: timeZone)
        return try await client.send(.post, path: ["api", "v1", "ai", "conversations", conversationID, "guide"],
                                     body: JSONEncoder().encode(body), bearerToken: accessToken)
    }

    func prepareIntent(conversationID: String, baseVersion: Int, mode: IntentMode,
                       using accessToken: String) async throws -> TravelIntentSnapshot {
        let payload = IntentRequest(conversationId: conversationID, baseIntentVersion: baseVersion,
                                    timeZone: TimeZone.current.identifier, mode: mode)
        return try await intentRequest {
            try await client.send(.post, path: ["api", "v1", "ai", "intents", "parse"],
                                  body: JSONEncoder().encode(payload), bearerToken: accessToken)
        }
    }

    func confirmIntent(snapshotID: String, details: TravelIntentDetails,
                       using accessToken: String) async throws -> TravelIntentSnapshot {
        try await intentRequest {
            try await client.send(.patch, path: ["api", "v1", "ai", "intents", snapshotID],
                                  body: JSONEncoder().encode(details), bearerToken: accessToken)
        }
    }

    func latestPlanningJob(intentID: String, kind: PlanningJobKind,
                           using accessToken: String) async throws -> LatestPlanningJob {
        try await client.send(.get, path: ["api", "v1", "planning", "jobs"],
                              query: [URLQueryItem(name: "intentId", value: intentID),
                                      URLQueryItem(name: "kind", value: kind.rawValue)], bearerToken: accessToken)
    }

    func travelReferences(intentID: String, using accessToken: String) async throws -> TravelReferenceReport {
        try await client.send(.get, path: ["api", "v1", "planning", "intents", intentID, "references"],
                              bearerToken: accessToken)
    }

    func submitPlanningJob(intentID: String, kind: PlanningJobKind, requestKey: String,
                           using accessToken: String) async throws -> PlanningJob {
        do {
            return try await client.send(.post, path: ["api", "v1", "planning", "jobs"],
                                         body: JSONEncoder().encode(PlanningSubmission(intentId: intentID, kind: kind)),
                                         bearerToken: accessToken, idempotencyKey: requestKey)
        } catch APIClientError.server(status: 409, code: _, requestId: _) {
            throw IntentRequestError.stale
        } catch APIClientError.server(status: 422, code: _, requestId: _) {
            throw IntentRequestError.tooManyStops
        }
    }

    func baselinePlans(jobID: String, using accessToken: String) async throws -> BaselinePlans {
        try await client.send(.get, path: ["api", "v1", "planning", "jobs", jobID, "plans"], bearerToken: accessToken)
    }

    func saveTrip(sourceJobID: String, using accessToken: String) async throws -> SavedTrip {
        guard let job = Int64(sourceJobID) else { throw IntentRequestError.invalid }
        return try await client.send(.post, path: ["api", "v1", "trips"],
                                     body: JSONEncoder().encode(SaveTripBody(sourceJobId: job)), bearerToken: accessToken)
    }

    func savedTrips(cursor: String?, using accessToken: String) async throws -> SavedTrip.Page {
        try await client.send(.get, path: ["api", "v1", "trips"],
                              query: cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [],
                              bearerToken: accessToken)
    }

    func savedTrip(id: String, using accessToken: String) async throws -> SavedTrip {
        try await client.send(.get, path: ["api", "v1", "trips", id], bearerToken: accessToken)
    }

    func evaluateDetours(jobID: String, query: DetourQuery, using accessToken: String) async throws -> DetourReport {
        try await client.send(.post, path: ["api", "v1", "planning", "jobs", jobID, "detours"],
                              body: JSONEncoder().encode(query), bearerToken: accessToken)
    }

    func comparePlans(intentID: String, query: PlanComparisonQuery, using accessToken: String) async throws -> RouteComparisonReport {
        try await client.send(.post, path: ["api", "v1", "planning", "intents", intentID, "options"],
                              body: JSONEncoder().encode(query), bearerToken: accessToken)
    }

    func baselineBatch(intentID: String, using accessToken: String) async throws -> BaselineBatch {
        try await client.send(.get, path: ["api", "v1", "planning", "intents", intentID, "baselines"], bearerToken: accessToken)
    }

    func submitBaselineBatch(intentID: String, key: UUID, using accessToken: String) async throws -> BaselineBatch {
        do {
            return try await client.send(.post, path: ["api", "v1", "planning", "intents", intentID, "baselines"],
                                         bearerToken: accessToken, idempotencyKey: key.uuidString)
        } catch APIClientError.server(status: 409, code: _, requestId: _) {
            throw IntentRequestError.stale
        } catch APIClientError.server(status: 422, code: _, requestId: _) {
            throw IntentRequestError.tooManyStops
        }
    }

    func planningJob(id: String, using accessToken: String) async throws -> PlanningJob {
        try await client.send(.get, path: ["api", "v1", "planning", "jobs", id], bearerToken: accessToken)
    }

    func cancelPlanningJob(id: String, using accessToken: String) async throws -> PlanningJob {
        try await client.send(.post, path: ["api", "v1", "planning", "jobs", id, "cancel"], bearerToken: accessToken)
    }

    func planningEvents(jobID: String, after cursor: Int,
                        using accessToken: String) async throws -> AsyncThrowingStream<PlanningJob, Error> {
        guard let base = URL(string: origin) else { throw APIClientError.invalidAddress }
        let url = ["api", "v1", "planning", "jobs", jobID, "events"]
            .reduce(base) { url, component in url.appending(path: component, directoryHint: .notDirectory) }
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(String(cursor), forHTTPHeaderField: "Last-Event-ID")
        let (bytes, response) = try await Self.session.bytes(for: request)
        let transfer = bytes.task
        guard let http = response as? HTTPURLResponse else {
            transfer.cancel()
            throw APIClientError.invalidResponse
        }
        guard http.statusCode == 200 else {
            transfer.cancel()
            throw APIClientError.server(status: http.statusCode, code: nil,
                                        requestId: http.value(forHTTPHeaderField: "X-Request-Id"))
        }
        guard response.mimeType == "text/event-stream" else {
            transfer.cancel()
            throw APIClientError.invalidResponse
        }
        return AsyncThrowingStream { continuation in
            let reader = Task {
                do {
                    var parser = PlanningEventParser()
                    for try await byte in bytes {
                        if let event = try parser.consume(byte) {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                reader.cancel()
                transfer.cancel()
            }
        }
    }

    private func intentRequest<Value: Sendable>(_ action: () async throws -> Value) async throws -> Value {
        do {
            return try await action()
        } catch APIClientError.server(status: 400, code: _, requestId: _) {
            throw IntentRequestError.invalid
        } catch APIClientError.server(status: 409, code: _, requestId: _) {
            throw IntentRequestError.stale
        } catch APIClientError.server(status: 502, code: _, requestId: _) {
            throw IntentRequestError.invalidModelOutput
        } catch APIClientError.server(status: 503, code: _, requestId: _) {
            throw IntentRequestError.modelUnavailable
        } catch APIClientError.server(status: 504, code: _, requestId: _) {
            throw IntentRequestError.modelUnavailable
        }
    }

    private func pagination(_ cursor: String?) -> [URLQueryItem] {
        cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? []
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
    private struct NewConversation: Encodable { let title: String; let firstMessage: String }
    private struct NewMessage: Encodable { let clientMessageId: UUID; let content: String }
    private struct GuideRequest: Encodable { let messageId: String?; let timeZone: String }
    private struct SaveTripBody: Encodable { let sourceJobId: Int64 }
    private struct PlanningSubmission: Encodable {
        let intentId: String
        let kind: PlanningJobKind
    }
    enum ConversationWriteError: Error { case invalid, conflict }
    enum IntentMode: String, Encodable, Sendable { case model = "MODEL", manual = "MANUAL" }
    enum IntentRequestError: Error { case invalid, stale, invalidModelOutput, modelUnavailable, tooManyStops }

    private struct IntentRequest: Encodable {
        let conversationId: String
        let baseIntentVersion: Int
        let timeZone: String
        let mode: IntentMode
    }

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
