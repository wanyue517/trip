import SwiftUI
import SwiftData

struct HomeView: View {
    let ownerID: String
    let localStore: ModelContainer?
    let session: AccountSession
    @State private var draft = ""
    @State private var draftRequestID = UUID()
    @State private var keyedDraft = ""
    @State private var draftContext: ModelContext?
    @State private var draftRecord: LocalDraft?
    @State private var draftStorageError = false

    let openHistory: () -> Void
    let signIn: (String) -> Void
    @Binding var incomingDraft: String?
    @State private var preferences: TravelPreferences?
    @State private var recent: [TravelConversation]?
    @State private var created: TravelConversation?
    @State private var submitting = false
    @State private var showConversation = false

    var body: some View {
        AppScaffold {
            header
            hero
            if draftStorageError {
                AppText("草稿暂时未能保存到本机。", role: .caption, color: TripTheme.Palette.danger)
            }
            if let message = session.errorMessage {
                AppText(message, color: TripTheme.Palette.danger)
            }
            recentSection
        }
        .navigationDestination(isPresented: $showConversation) {
            if let created { TravelConversationView(conversation: created, session: session) }
        }
        .task {
            loadDraft()
            if let pending = incomingDraft, session.user != nil {
                draft = pending
                incomingDraft = nil
            }
            guard session.user != nil else { return }
            preferences = await session.preferences()
            if let page = await session.authorized({ api, token in
                try await api.conversations(using: token, cursor: nil)
            }) {
                recent = Array(page.list.prefix(2))
            }
        }
        .onChange(of: draft) { _, value in persistDraft(value) }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center) {
                greeting
                Spacer(minLength: TripTheme.Space.small)
                originLink
            }
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                greeting
                originLink
            }
        }
    }

    private var greeting: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.xs) {
            AppText(session.user.map { "你好，\($0.displayName)" } ?? "轻旅 AI", role: .caption,
                    color: TripTheme.Palette.secondaryText)
            AppText("下一站想去哪里", role: .section)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home-trip-question")
        }
    }

    @ViewBuilder private var originLink: some View {
        if session.user != nil {
            NavigationLink {
                TravelPreferencesView(session: session, onSaved: { preferences = $0 })
            } label: {
                let city = preferences?.homeCity ?? ""
                Label(city.isEmpty ? "设置出发城市" : "\(city) · 出发", systemImage: "location.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TripTheme.Palette.action)
                    .padding(.horizontal, TripTheme.Space.medium)
                    .frame(minHeight: TripTheme.Layout.hitTarget)
                    .background(TripTheme.Palette.surface, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var hero: some View {
        VStack(spacing: TripTheme.Space.large) {
            HStack(alignment: .top) {
                Label("轻旅 AI 规划师", systemImage: "sparkles")
                    .font(.headline)
                    .foregroundStyle(TripTheme.Palette.action)
                Spacer(minLength: TripTheme.Space.xs)
                AppText("支持语音", role: .caption, color: TripTheme.Palette.secondaryText)
                    .padding(.horizontal, TripTheme.Space.small)
                    .padding(.vertical, TripTheme.Space.xs)
                    .background(TripTheme.Palette.surface, in: Capsule())
            }
            HoldToTalk(large: true) { transcript in
                draft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                draft = draft.isEmpty ? transcript : draft + "\n" + transcript
                Task { await createConversation() }
            }
            .disabled(submitting)
            HStack(spacing: TripTheme.Space.small) {
                TextField("想去哪、玩几天、和谁一起…", text: $draft, axis: .vertical)
                    .font(.body)
                    .lineLimit(1...4)
                    .accessibilityLabel("输入旅行计划")
                    .accessibilityIdentifier("planner-home-prompt")
                PlannerIconButton(title: "生成旅行路线", icon: "arrow.up", prominent: true, loading: submitting) {
                    Task { await createConversation() }
                }
                .disabled(content.isEmpty || content.utf16.count > 4000 || submitting)
            }
            .padding(.leading, TripTheme.Space.medium)
            .padding(.trailing, TripTheme.Space.xs)
            .frame(minHeight: TripTheme.Layout.fieldHeight)
            .background(TripTheme.Palette.surface, in: RoundedRectangle(cornerRadius: TripTheme.Radius.field))
            if content.utf16.count > 4000 {
                AppText("一条消息最多可输入 4000 个字符。", role: .caption, color: TripTheme.Palette.danger)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: TripTheme.Space.small) { suggestions }
                VStack(alignment: .leading, spacing: TripTheme.Space.small) { suggestions }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(TripTheme.Space.gutter)
        .background(TripTheme.Palette.heroWash, in: RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
        .shadow(color: TripTheme.Depth.shadow, radius: TripTheme.Depth.radius, y: TripTheme.Depth.offset)
    }

    private var suggestions: some View {
        ForEach(["周末高铁 2 小时圈", "川渝结伴 6 日"], id: \.self) { example in
            Button {
                draft = example
            } label: {
                AppText(example, role: .caption)
                    .padding(.horizontal, TripTheme.Space.medium)
                    .frame(minHeight: TripTheme.Layout.hitTarget)
                    .background(TripTheme.Palette.surface, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var recentSection: some View {
        if session.user == nil {
            AppButton(title: "登录后生成路线", variant: .secondary) { signIn(content) }
        } else {
            VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
                HStack {
                    AppText("最近规划", role: .card).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("全部规划", action: openHistory)
                        .frame(minHeight: TripTheme.Layout.hitTarget)
                }
                if let recent, !recent.isEmpty {
                    ForEach(recent) { item in
                        NavigationLink {
                            TravelConversationView(conversation: item, session: session)
                        } label: {
                            AppCard {
                                HStack(spacing: TripTheme.Space.medium) {
                                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                        .foregroundStyle(TripTheme.Palette.action)
                                        .accessibilityHidden(true)
                                    AppText(item.title, role: .card)
                                    Spacer()
                                    Image(systemName: "chevron.right").accessibilityHidden(true)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } else if recent?.isEmpty == true {
                    AppText("还没有旅行规划", color: TripTheme.Palette.secondaryText)
                }
            }
        }
    }

    private var content: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func createConversation() async {
        guard !content.isEmpty, content.utf16.count <= 4000, !submitting else { return }
        guard session.user != nil else { signIn(content); return }
        submitting = true
        defer { submitting = false }
        let message = content
        updateDraftKey(draft)
        let key = draftRequestID
        let title = String((message.components(separatedBy: .newlines).first ?? message).unicodeScalars.prefix(50))
        if let conversation = await session.authorized({ api, token in
            try await api.createConversation(title: title, firstMessage: message, requestID: key, using: token)
        }) {
            if content == message { draft = "" }
            let remaining = (recent ?? []).filter { $0.id != conversation.id }
            recent = Array(([conversation] + remaining).prefix(2))
            created = conversation
            showConversation = true
        }
    }

    private func loadDraft() {
        guard draftContext == nil, let localStore else { return }
        let context = ModelContext(localStore)
        context.autosaveEnabled = false
        let owner = ownerID
        var query = FetchDescriptor<LocalDraft>(predicate: #Predicate { $0.ownerID == owner },
                                                sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        query.fetchLimit = 1
        do {
            if let saved = try context.fetch(query).first {
                guard let text = String(data: saved.payload, encoding: .utf8) else {
                    draftStorageError = true
                    return
                }
                draftRecord = saved
                draft = text
                draftRequestID = saved.draftID
                keyedDraft = text
            }
            draftContext = context
        } catch {
            draftStorageError = true
        }
    }

    private func persistDraft(_ text: String) {
        updateDraftKey(text)
        if let draftRecord, draftRecord.payload == Data(text.utf8), !draftStorageError { return }
        guard let draftContext else {
            draftStorageError = true
            return
        }
        let payload = Data(text.utf8)
        if let draftRecord {
            draftRecord.draftID = draftRequestID
            draftRecord.payload = payload
            draftRecord.updatedAt = .now
        } else {
            let record = LocalDraft(ownerID: ownerID, draftID: draftRequestID, payload: payload)
            draftContext.insert(record)
            draftRecord = record
        }
        do {
            try draftContext.save()
            draftStorageError = false
        } catch {
            draftStorageError = true
        }
    }

    private func updateDraftKey(_ text: String) {
        if keyedDraft != text {
            keyedDraft = text
            draftRequestID = UUID()
        }
    }
}
