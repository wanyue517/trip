import SwiftUI

struct ConversationPage<Item: Codable & Sendable>: Codable, Sendable {
    let list: [Item]
    let nextCursor: String?
}

struct TravelConversation: Codable, Sendable, Identifiable {
    let id: String
    let title: String
    let updatedAt: String
}

struct TravelMessage: Codable, Sendable, Identifiable {
    let id: String
    let role: String
    let content: String
    let createdAt: String

    var sender: String {
        switch role.lowercased() {
        case "user": "我"
        case "assistant": "旅行助手"
        default: "系统"
        }
    }
}

struct TravelHistoryView: View {
    let session: AccountSession

    var body: some View {
        HistoryPageView(
            session: session, title: "旅行会话", emptyTitle: "还没有旅行会话",
            fetch: { api, token, cursor in try await api.conversations(using: token, cursor: cursor) },
            row: { item in
                NavigationLink {
                    TravelConversationView(conversation: item, session: session)
                } label: {
                    AppCard {
                        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                            AppText(item.title, role: .card)
                            HistoryTimestamp(iso8601: item.updatedAt)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(.plain)
            }, footer: { EmptyView() }
        )
    }
}

struct TravelConversationView: View {
    private static let messageLimit = 4000
    let conversation: TravelConversation
    let session: AccountSession
    @State private var text = ""
    @State private var pending: Submission?
    @State private var acknowledged: TravelMessage?
    @State private var sending = false
    @State private var showsSpeechInput = false
    @State private var speechInputID = UUID()

    var body: some View {
        HistoryPageView(
            session: session, title: conversation.title, emptyTitle: "还没有历史消息", oldestFirst: true,
            incoming: acknowledged,
            fetch: { api, token, cursor in
                try await api.messages(conversationID: conversation.id, using: token, cursor: cursor)
            },
            row: { message in
                AppCard {
                    VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                        AppText(message.sender, role: .card)
                        HistoryTimestamp(iso8601: message.createdAt)
                        AppText(message.content)
                            .textSelection(.enabled)
                    }
                }
            }, footer: { composer }
        )
        .navigationDestination(isPresented: $showsSpeechInput) {
            SpeechInputView(initialText: text, fieldTitle: "旅行消息", messageLimit: Self.messageLimit) { updated in
                text = updated
            }
            .id(speechInputID)
        }
    }

    private var composer: some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                AppTextArea(title: "旅行消息", placeholder: "补充目的地、日期或同行人数", value: $text,
                            error: tooLong ? "一条消息最多可输入 \(Self.messageLimit) 个字符。" : nil)
                    .disabled(sending)
                AppButton(title: "语音输入", icon: "mic", variant: .secondary, disabled: sending) {
                    speechInputID = UUID()
                    showsSpeechInput = true
                }
                AppButton(title: "发送消息", loading: sending,
                          disabled: session.isBusy || content.isEmpty || tooLong) {
                    Task { await send() }
                }
                NavigationLink("核对旅行意图") {
                    TravelIntentReviewView(conversationID: conversation.id, session: session)
                }
                .buttonStyle(AppActionStyle(variant: .secondary))
                .disabled(session.isBusy)
            }
        }
    }

    private var content: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var tooLong: Bool { content.utf16.count > Self.messageLimit }

    private func send() async {
        guard !sending, !content.isEmpty, !tooLong else { return }
        let submission = pending.flatMap { $0.content == content ? $0 : nil } ?? Submission(content: content)
        pending = submission
        sending = true
        defer { sending = false }
        if let message = await session.authorized({ api, token in
            try await api.sendMessage(conversationID: conversation.id, content: submission.content,
                                      messageID: submission.id, using: token)
        }) {
            acknowledged = message
            text = ""
            pending = nil
        }
    }

    private struct Submission {
        let id = UUID()
        let content: String
    }
}

private struct HistoryPageView<Item: Codable & Sendable & Identifiable, Row: View, Footer: View>: View {
    let session: AccountSession
    let title: String
    let emptyTitle: String
    var oldestFirst = false
    var incoming: Item? = nil
    let fetch: (AccountAPI, String, String?) async throws -> ConversationPage<Item>
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let footer: () -> Footer

    @State private var items = [Item]()
    @State private var cursor: String?
    @State private var loaded = false
    @State private var loading = false
    @State private var attemptedLoad = false

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else {
                if let error = session.errorMessage {
                    AppText(error, color: TripTheme.Palette.danger)
                }
                if loaded || !items.isEmpty {
                    if items.isEmpty {
                        AppStateView(title: emptyTitle, icon: "bubble.left.and.bubble.right")
                    }
                    if oldestFirst { loadMore }
                    ForEach(oldestFirst ? Array(items.reversed()) : items, content: row)
                    if !oldestFirst { loadMore }
                }
                if !loaded {
                    if loading || !attemptedLoad {
                        ProgressView("正在读取")
                    } else {
                        AppButton(title: "重试读取", variant: .secondary) { Task { await load() } }
                    }
                }
                footer()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            if !loaded { await load() }
        }
        .onChange(of: incoming?.id, initial: true) { _, _ in
            if let incoming, !items.contains(where: { $0.id == incoming.id }) {
                items.insert(incoming, at: 0)
            }
        }
    }

    @ViewBuilder private var loadMore: some View {
        if cursor != nil {
            AppButton(title: oldestFirst ? "加载更早的消息" : "加载更多会话",
                      variant: .secondary, loading: loading, disabled: session.isBusy) {
                Task { await load() }
            }
        }
    }

    private func load() async {
        guard !loading, session.user != nil else { return }
        loading = true
        attemptedLoad = true
        defer { loading = false }
        let requestedCursor = cursor
        if let page = await session.authorized({ api, token in try await fetch(api, token, requestedCursor) }) {
            let knownIDs = Set(items.map(\.id))
            items.append(contentsOf: page.list.filter { !knownIDs.contains($0.id) })
            cursor = page.nextCursor
            loaded = true
        }
    }
}

private struct HistoryTimestamp: View {
    let iso8601: String

    var body: some View {
        if let timestamp = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(iso8601))
            ?? (try? Date.ISO8601FormatStyle().parse(iso8601)) {
            AppText(timestamp.formatted(.dateTime.month().day().hour().minute()),
                    role: .caption, color: TripTheme.Palette.secondaryText)
        }
    }
}
