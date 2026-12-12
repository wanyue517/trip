import SwiftUI

struct FoundationProbeView: View {
    @State private var address = ServiceEndpoint.defaultAddress
    @State private var status: FoundationStatus?
    @State private var error: String?
    @State private var isLoading = false
    @State private var request: Task<Void, Never>?

    var body: some View {
        Form {
            Section("接口") {
                TextField("服务地址", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(isLoading)
                Button("检查连接", action: check)
                    .disabled(isLoading)
                if isLoading { ProgressView("正在检查") }
            }
            Section("连接结果") {
                if let status {
                    LabeledContent("数据库", value: status.database)
                    Text("数据库版本 \(status.schemaVersion)")
                        .accessibilityIdentifier("foundation-schema-version")
                }
                if let error { Text(error) }
            }
        }
        .navigationTitle("接口验证")
        .onDisappear { request?.cancel() }
    }

    private func check() {
        guard !isLoading else { return }
        status = nil
        error = nil
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            error = "请输入有效的服务地址。"
            return
        }
        isLoading = true
        request = Task {
            defer { isLoading = false }
            do {
                let client = try makeClient(url)
                let result: FoundationStatus = try await client.send(.get, path: ["api", "v1", "status"])
                try Task.checkCancellation()
                status = result
            } catch APIClientError.invalidAddress {
                error = "请输入有效的服务地址。"
            } catch APIClientError.server(let status, _, _) {
                error = "连接失败（HTTP \(status)）。"
            } catch {
                if !Task.isCancelled { self.error = "无法连接服务，请检查地址和网络。" }
            }
        }
    }

    private func makeClient(_ url: URL) throws -> APIClient {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--foundation-fixture") {
            return try APIClient(baseURL: url) { request in
                guard let url = request.url, ServiceEndpoint.isDefaultHTTP(url), url.path == "/api/v1/status",
                      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
                    throw APIClientError.invalidResponse
                }
                let responseBody = #"{"code":0,"message":"ok","requestId":"6535db65-ffd8-4aca-9066-4f04227e6736","data":{"database":"UP","schemaVersion":"008"}}"#
                return (Data(responseBody.utf8), response)
            }
        }
        #endif
        return try APIClient(baseURL: url)
    }

    private struct FoundationStatus: Decodable, Sendable {
        let database: String
        let schemaVersion: String
    }
}
