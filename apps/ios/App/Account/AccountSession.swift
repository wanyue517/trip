import Foundation
import Observation

@MainActor
@Observable
final class AccountSession {
    private(set) var user: AccountProfile?
    private(set) var serviceAddress: String
    private(set) var isBusy = false
    private(set) var errorMessage: String?

    private let defaults: UserDefaults
    private let addressKey: String
    private let store: KeychainTokenStore
    private let transport: APIClient.Transport?

    init(defaults: UserDefaults = .standard, addressKey: String = "trip.account.serviceAddress",
         service: String = "com.wanyue.trip.account",
         initialAddress: String = ServiceEndpoint.defaultAddress, transport: APIClient.Transport? = nil) {
        self.defaults = defaults
        self.addressKey = addressKey
        self.store = KeychainTokenStore(service: service)
        self.transport = transport
        self.serviceAddress = defaults.string(forKey: addressKey) ?? initialAddress
    }

    func restore() async {
        guard user == nil, !serviceAddress.isEmpty else { return }
        await perform {
            let api = try AccountAPI(address: serviceAddress, transport: transport)
            guard let tokens = try await store.load(accountID: api.origin) else { return }
            do {
                user = try await api.profile(using: tokens.accessToken)
            } catch APIClientError.server(status: 401, code: _, requestId: _) {
                do {
                    user = try await refresh(using: api, tokens: tokens).user
                } catch APIClientError.server(status: 401, code: _, requestId: _) {
                    try await store.delete(accountID: api.origin)
                    throw SignInNotice.expired
                }
            }
        }
    }

    func signIn(address: String, username: String, password: String, invitation: String?) async {
        await perform {
            let api = try AccountAPI(address: address, transport: transport)
            let result = try await api.signIn(username: username, password: password, invitation: invitation)
            do {
                try await store.save(result.tokens, accountID: api.origin)
            } catch {
                // A session that the client cannot retain should not stay active unnecessarily.
                try? await api.logout(using: result.accessToken)
                throw error
            }
            defaults.set(api.origin, forKey: addressKey)
            serviceAddress = api.origin
            user = result.user
        }
    }

    func preferences(patch: TravelPreferences.Patch? = nil) async -> TravelPreferences? {
        await authorized { api, accessToken in
            do {
                return try await api.preferences(using: accessToken, patch: patch)
            } catch APIClientError.server(status: 400, code: _, requestId: _) {
                throw SignInNotice.invalidPreferences
            }
        }
    }

    func authorized<Value: Sendable>(_ request: (AccountAPI, String) async throws -> Value) async -> Value? {
        while isBusy {
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return nil }
        }
        guard !Task.isCancelled else { return nil }
        var result: Value?
        await perform {
            let api = try AccountAPI(address: serviceAddress, transport: transport)
            guard let tokens = try await store.load(accountID: api.origin) else {
                user = nil
                throw SignInNotice.expired
            }
            do {
                result = try await retryAfterRefresh(api: api, tokens: tokens, request: request)
            } catch APIClientError.server(status: 401, code: _, requestId: _) {
                try await store.delete(accountID: api.origin)
                user = nil
                throw SignInNotice.expired
            }
        }
        return result
    }

    private func retryAfterRefresh<Value: Sendable>(
        api: AccountAPI, tokens: SessionTokens, request: (AccountAPI, String) async throws -> Value
    ) async throws -> Value {
        do {
            return try await request(api, tokens.accessToken)
        } catch APIClientError.server(status: 401, code: _, requestId: _) {
            let renewed = try await refresh(using: api, tokens: tokens)
            return try await request(api, renewed.accessToken)
        }
    }

    func logout() async {
        await perform {
            let api = try AccountAPI(address: serviceAddress, transport: transport)
            if let tokens = try await store.load(accountID: api.origin) {
                do {
                    try await api.logout(using: tokens.accessToken)
                } catch APIClientError.server(status: 401, code: _, requestId: _) {
                    do {
                        let updated = try await refresh(using: api, tokens: tokens)
                        try await api.logout(using: updated.accessToken)
                    } catch APIClientError.server(status: 401, code: _, requestId: _) {
                        // The server no longer accepts this session.
                    }
                }
            }
            try await store.delete(accountID: api.origin)
            user = nil
        }
    }

    private func refresh(using api: AccountAPI, tokens: SessionTokens) async throws -> AccountCredentials {
        let updated = try await api.rotate(tokens.refreshToken)
        do {
            try await store.save(updated.tokens, accountID: api.origin)
        } catch {
            try? await api.logout(using: updated.accessToken)
            try? await store.delete(accountID: api.origin)
            user = nil
            throw error
        }
        return updated
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await operation()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = message(for: error)
        }
    }

    private func message(for error: Error) -> String {
        switch error {
        case SignInNotice.expired: "登录已过期，请重新登录。"
        case SignInNotice.invalidPreferences: "旅行偏好格式有误，请检查出发城市和选项。"
        case AccountAPI.ConversationWriteError.invalid: "旅行消息格式有误，请检查文字长度。"
        case AccountAPI.ConversationWriteError.conflict: "这次提交与已保存的消息冲突，请返回会话列表查看。"
        case AccountAPI.IntentRequestError.invalid: "请检查会话是否有消息，以及地点、日期和天数是否有效。"
        case AccountAPI.IntentRequestError.stale: "会话或意图已更新，请重新读取后再准备意图。"
        case AccountAPI.IntentRequestError.invalidModelOutput: "模型结果无法读取，可以重试或手动填写。"
        case AccountAPI.IntentRequestError.modelUnavailable: "模型暂时不可用，可以先手动填写。"
        case AccountAPI.IntentRequestError.tooManyStops: "基准路线最多支持十个必去地点，请调整旅行意图。"
        case is KeychainTokenStore.KeychainError: "暂时无法读取或保存登录信息，请解锁设备后重试。"
        case APIClientError.invalidAddress: "请输入有效的 HTTPS 服务地址，或使用默认测试地址。"
        case APIClientError.server(status: 400, code: _, requestId: _): "账号、密码或邀请码格式有误。"
        case APIClientError.server(status: 401, code: _, requestId: _): "账号或密码不正确，或登录已过期。"
        case APIClientError.server(status: 403, code: _, requestId: _): "邀请码无效、过期或已使用。"
        case APIClientError.server(status: 404, code: _, requestId: _): "请求的数据已不可访问。"
        case APIClientError.server(status: 409, code: _, requestId: _): "这个账号名已被使用。"
        case APIClientError.server(status: 429, code: _, requestId: _): "操作过于频繁，请稍后重试。"
        default: "暂时无法连接账号服务，请检查地址和网络。"
        }
    }

    private enum SignInNotice: Error { case expired, invalidPreferences }

    static func makeDefault() -> AccountSession {
        #if DEBUG
        if let id = AccountFixture.id {
            return AccountSession(addressKey: "trip.account.fixture.address." + id.uuidString,
                                  service: "com.wanyue.trip.account.fixture." + id.uuidString,
                                  initialAddress: "https://account.example.test", transport: AccountFixture.exchange)
        }
        #endif
        return AccountSession()
    }
}
