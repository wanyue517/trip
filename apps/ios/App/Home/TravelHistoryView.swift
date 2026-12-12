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
                        HStack(spacing: TripTheme.Space.medium) {
                            Image(systemName: "bubble.left.and.text.bubble.right")
                                .foregroundStyle(TripTheme.Palette.action)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: TripTheme.Space.xs) {
                                AppText(item.title, role: .card)
                                HistoryTimestamp(iso8601: item.updatedAt)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(TripTheme.Palette.secondaryText)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(.plain)
            }, afterRows: { EmptyView() }, footer: { EmptyView() }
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
    @State private var intent: TravelIntentSnapshot?

    var body: some View {
        HistoryPageView(
            session: session, title: conversation.title, emptyTitle: "还没有历史消息", oldestFirst: true,
            incoming: acknowledged,
            onVisit: loadIntent,
            fetch: { api, token, cursor in
                try await api.messages(conversationID: conversation.id, using: token, cursor: cursor)
            },
            row: { ConversationBubble(message: $0) }, afterRows: { conditions }, footer: { composer }
        )
        .navigationDestination(isPresented: $showsSpeechInput) {
            SpeechInputView(initialText: text, fieldTitle: "旅行消息", messageLimit: Self.messageLimit) { updated in
                text = updated
            }
            .id(speechInputID)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            if tooLong {
                AppText("一条消息最多可输入 \(Self.messageLimit) 个字符。", role: .caption, color: TripTheme.Palette.danger)
            }
            HStack(spacing: TripTheme.Space.xs) {
                TextField("继续补充旅行要求", text: $text, axis: .vertical)
                    .font(.body)
                    .lineLimit(1...4)
                    .accessibilityLabel("继续补充旅行要求")
                    .disabled(sending)
                PlannerIconButton(title: "语音输入", icon: "mic") {
                    speechInputID = UUID()
                    showsSpeechInput = true
                }
                .disabled(sending)
                PlannerIconButton(title: "发送消息", icon: "arrow.up", prominent: true, loading: sending) {
                    Task { await send() }
                }
                .disabled(session.isBusy || content.isEmpty || tooLong)
            }
            .padding(.leading, TripTheme.Space.medium)
            .padding(.trailing, TripTheme.Space.xs)
            .frame(minHeight: TripTheme.Layout.fieldHeight)
            .background(TripTheme.Palette.softSurface, in: RoundedRectangle(cornerRadius: TripTheme.Radius.field))
        }
        .padding(TripTheme.Space.medium)
        .background(TripTheme.Palette.surface)
    }

    private var conditions: some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
                Label("旅行条件", systemImage: "checkmark.circle")
                    .font(.headline)
                    .foregroundStyle(TripTheme.Palette.action)
                if let intent {
                    if let from = intent.details.origin, let to = intent.details.destination {
                        AppText("\(from) → \(to)", role: .card)
                    }
                    if let days = intent.details.days { AppTag(text: "\(days) 天") }
                    if !intent.details.mustVisit.isEmpty {
                        AppText("必去 · " + intent.details.mustVisit.joined(separator: "、"))
                    }
                    if intent.status == .confirmed {
                        NavigationLink("查看全部规划") { AllRoutePlansView(intent: intent, session: session) }
                            .buttonStyle(AppActionStyle())
                    }
                }
                NavigationLink("核对旅行意图") {
                    TravelIntentReviewView(conversationID: conversation.id, session: session) { intent = $0 }
                }
                .buttonStyle(AppActionStyle(variant: intent?.status == .confirmed ? .secondary : .primary))
                .disabled(session.isBusy)
            }
        }
    }

    private func loadIntent() async {
        if let current = await session.authorized({ api, token in
            try await api.currentIntent(conversationID: conversation.id, using: token)
        }) { intent = current.intent }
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
            intent = nil
        }
    }

    private struct Submission {
        let id = UUID()
        let content: String
    }
}

private struct ConversationBubble: View {
    let message: TravelMessage

    private var sentByUser: Bool { message.role.lowercased() == "user" }

    var body: some View {
        VStack(alignment: sentByUser ? .trailing : .leading, spacing: TripTheme.Space.xs) {
            AppText(message.sender, role: .caption, color: TripTheme.Palette.secondaryText)
            AppText(message.content, color: sentByUser ? .white : TripTheme.Palette.text)
                .textSelection(.enabled)
                .padding(TripTheme.Space.medium)
                .background(sentByUser ? TripTheme.Palette.action : TripTheme.Palette.surface,
                            in: RoundedRectangle(cornerRadius: TripTheme.Radius.field))
            HistoryTimestamp(iso8601: message.createdAt)
        }
        .padding(sentByUser ? .leading : .trailing, TripTheme.Space.gutter)
        .frame(maxWidth: .infinity, alignment: sentByUser ? .trailing : .leading)
    }
}

private struct HistoryPageView<Item: Codable & Sendable & Identifiable, Row: View, AfterRows: View, Footer: View>: View {
    let session: AccountSession
    let title: String
    let emptyTitle: String
    var oldestFirst = false
    var incoming: Item? = nil
    var onVisit: (() async -> Void)? = nil
    let fetch: (AccountAPI, String, String?) async throws -> ConversationPage<Item>
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let afterRows: () -> AfterRows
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
                if oldestFirst {
                    AppHeader(title: "旅行规划")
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
                afterRows()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if session.user != nil { footer() }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            if !loaded { await load() }
            if loaded { await onVisit?() }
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
