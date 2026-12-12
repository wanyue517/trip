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
    @State private var incoming: [TravelMessage] = []
    @State private var sending = false
    @State private var responding = false
    @State private var guideTurn: ConversationGuideTurn?
    @State private var guideMessageID: String?
    @State private var guideRevision = UUID()
    @State private var shouldRespond = true
    @State private var voiceStatus: String?

    var body: some View {
        HistoryPageView(
            session: session, title: conversation.title, emptyTitle: "还没有历史消息", oldestFirst: true,
            incoming: incoming,
            fetch: { api, token, cursor in
                try await api.messages(conversationID: conversation.id, using: token, cursor: cursor)
            },
            row: { ConversationBubble(message: $0) }, afterRows: { guideStatus }, footer: { composer }
        )
        .task(id: guideRevision) { if shouldRespond { await respond() } }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            if tooLong {
                AppText("一条消息最多可输入 \(Self.messageLimit) 个字符。", role: .caption, color: TripTheme.Palette.danger)
            }
            if let voiceStatus {
                AppText(voiceStatus, role: .caption, color: TripTheme.Palette.secondaryText)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack(spacing: TripTheme.Space.xs) {
                TextField("继续补充旅行要求", text: $text, axis: .vertical)
                    .font(.body)
                    .lineLimit(1...4)
                    .accessibilityLabel("继续补充旅行要求")
                    .disabled(sending)
                HoldToTalk(statusChanged: { voiceStatus = $0 }) { transcript in
                    text = content.isEmpty ? transcript : content + "\n" + transcript
                    Task { await send() }
                }
                .disabled(sending)
                PlannerIconButton(title: "发送消息", icon: "arrow.up", prominent: true, loading: sending) {
                    Task { await send() }
                }
                .disabled(content.isEmpty || tooLong || sending)
            }
            .padding(.leading, TripTheme.Space.medium)
            .padding(.trailing, TripTheme.Space.xs)
            .frame(minHeight: TripTheme.Layout.fieldHeight)
            .background(TripTheme.Palette.softSurface, in: RoundedRectangle(cornerRadius: TripTheme.Radius.field))
        }
        .padding(TripTheme.Space.medium)
        .background(TripTheme.Palette.surface)
    }

    @ViewBuilder private var guideStatus: some View {
        if responding {
            ProgressView("旅行助手正在整理")
        } else if let guideTurn {
            switch guideTurn.state {
            case .planning:
                if let intent = guideTurn.intent {
                    ConversationRouteCards(intent: intent, session: session).id(intent.id)
                }
            case .queuedLater:
                AppText("还有路线正在查询，我会接着处理这次规划。", color: TripTheme.Palette.secondaryText)
                AppButton(title: "继续查询", variant: .quiet) { guideRevision = UUID() }
            case .tooManyStops:
                AppText("这次必去地点有点多。可以告诉我哪些地点要优先保留。")
            case .waiting:
                AppText("告诉我你从哪出发、想去哪。我会接着问需要补充的地方。", color: TripTheme.Palette.secondaryText)
            case .asking:
                EmptyView()
            }
        } else if session.errorMessage != nil {
            AppButton(title: "让旅行助手继续", variant: .quiet) { guideRevision = UUID() }
        }
    }

    private func respond() async {
        let revision = guideRevision
        let messageID = guideMessageID
        let zone = TimeZone.current.identifier
        responding = true
        defer { if guideRevision == revision { responding = false } }
        for index in 0..<5 {
            guard let turn = await session.authorized({ api, token in
                try await api.guideConversation(conversationID: conversation.id, messageID: messageID,
                                                timeZone: zone, using: token)
            }), !Task.isCancelled, revision == guideRevision else { return }
            if let reply = turn.reply { addIncoming(reply) }
            guideTurn = turn
            if turn.state != .queuedLater { return }
            if index < 4 {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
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
        shouldRespond = false
        guideRevision = UUID()
        responding = false
        defer { sending = false }
        if let message = await session.authorized({ api, token in
            try await api.sendMessage(conversationID: conversation.id, content: submission.content,
                                      messageID: submission.id, using: token)
        }) {
            addIncoming(message)
            if content == submission.content { text = "" }
            pending = nil
            guideTurn = nil
            guideMessageID = message.id
            shouldRespond = true
            guideRevision = UUID()
        }
    }

    private func addIncoming(_ message: TravelMessage) {
        if !incoming.contains(where: { $0.id == message.id }) { incoming.append(message) }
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
    var incoming: [Item] = []
    let fetch: (AccountAPI, String, String?) async throws -> ConversationPage<Item>
    @ViewBuilder let row: (Item) -> Row
    @ViewBuilder let afterRows: () -> AfterRows
    @ViewBuilder let footer: () -> Footer

    @State private var items = [Item]()
    @State private var cursor: String?
    @State private var loaded = false
    @State private var loading = false
    @State private var attemptedLoad = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let bottomMarker = "latest-conversation-turn"

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onChange(of: items.first?.id) { _, id in
                    guard oldestFirst, id != nil else { return }
                    Task { @MainActor in
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo(bottomMarker, anchor: .bottom)
                        }
                    }
                }
        }
    }

    private var page: some View {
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
                if oldestFirst { Color.clear.frame(height: 1).id(bottomMarker).accessibilityHidden(true) }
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
        }
        .onChange(of: incoming.map(\.id), initial: true) { _, _ in
            for item in incoming where !items.contains(where: { $0.id == item.id }) {
                items.insert(item, at: 0)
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
