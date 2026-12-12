import SwiftUI
import SwiftData

struct HomeView: View {
    let ownerID: String
    let localStore: ModelContainer?
    let session: AccountSession
    @State private var draft = ""
    @State private var draftRequestID = UUID()
    @State private var draftContext: ModelContext?
    @State private var draftRecord: LocalDraft?
    @State private var draftStorageError = false
    @State private var speech = false
    @State private var speechInputID = UUID()

    var body: some View {
        AppScaffold {
            VStack(alignment: .leading, spacing: TripTheme.Space.xs) {
                AppText(session.user.map { "你好，\($0.displayName)" } ?? "轻旅 AI", role: .caption,
                        color: TripTheme.Palette.secondaryText)
                AppText("下一站想去哪里", role: .headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("home-trip-question")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            hero
            if session.user != nil {
                NavigationLink("旅行会话") { TravelHistoryView(session: session) }
                    .buttonStyle(AppActionStyle(variant: .secondary))
            } else {
                NavigationLink("登录后生成路线") { AccountView(session: session) }
                    .buttonStyle(AppActionStyle(variant: .secondary))
            }
        }
        .navigationDestination(isPresented: $speech) {
            SpeechInputView(initialText: draft) { updated in draft = updated }
                .id(speechInputID)
        }
        .onAppear(perform: loadDraft)
        .onChange(of: draft) { _, value in persistDraft(value) }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
            Label("轻旅 AI 规划师", systemImage: "sparkles")
                .font(.headline)
                .foregroundStyle(TripTheme.Palette.action)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: TripTheme.Space.small) {
                AIVoiceButton {
                    speechInputID = UUID()
                    speech = true
                }
                AppText("点击话筒，说出旅行想法", color: TripTheme.Palette.secondaryText)
            }
            AppInput(title: "旅行计划", placeholder: "想去哪、玩几天、和谁一起", value: $draft)
            NavigationLink(draft.isEmpty ? "开始规划" : "继续编辑草稿") {
                DraftPreviewView(draft: $draft, requestID: $draftRequestID,
                                 storageError: $draftStorageError, session: session)
            }
            .buttonStyle(AppActionStyle(variant: .primary, large: true))
        }
        .padding(TripTheme.Space.gutter)
        .background {
            RoundedRectangle(cornerRadius: TripTheme.Radius.hero).fill(TripTheme.Palette.heroWash)
                .overlay(alignment: .topTrailing) { HeroRouteDecoration().padding(.top, TripTheme.Space.small) }
                .clipShape(RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
        }
        .overlay {
            RoundedRectangle(cornerRadius: TripTheme.Radius.hero)
                .strokeBorder(TripTheme.Palette.surface.opacity(0.8))
                .allowsHitTesting(false)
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
            }
            draftContext = context
        } catch {
            draftStorageError = true
        }
    }

    private func persistDraft(_ text: String) {
        if let draftRecord, draftRecord.payload == Data(text.utf8), !draftStorageError { return }
        draftRequestID = UUID()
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
}

private struct HeroRouteDecoration: View {
    var body: some View {
        Canvas { context, size in
            let width = size.width, height = size.height
            let start = CGPoint(x: width * 0.26, y: height * 0.85)
            let end = CGPoint(x: width * 0.92, y: height * 0.20)
            var path = Path()
            path.move(to: start)
            path.addCurve(to: end, control1: CGPoint(x: width * 0.90, y: height * 0.95),
                          control2: CGPoint(x: width * 0.46, y: height * 0.09))
            context.stroke(path, with: .color(TripTheme.Palette.action.opacity(0.22)),
                           style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 6]))
            for point in [start, end] {
                let marker = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
                context.fill(Path(ellipseIn: marker), with: .color(TripTheme.Palette.action.opacity(0.25)))
            }
        }
        .frame(width: 164, height: 150)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DraftPreviewView: View {
    @Binding var draft: String
    @Binding var requestID: UUID
    @Binding var storageError: Bool
    let session: AccountSession
    @State private var created: TravelConversation?
    @State private var showsConversation = false
    @State private var submitted = false

    var body: some View {
        AppScaffold {
            AppTextArea(title: "旅行需求", placeholder: "例如，成都出发，去乐山玩两天", value: $draft)
                .disabled(session.isBusy)
            if storageError {
                AppText("草稿未能保存到本机，请暂时保留此页面中的文字。", color: TripTheme.Palette.danger)
            }
            if session.user != nil {
                AppButton(title: "创建会话并发送", loading: session.isBusy, disabled: content.isEmpty || tooLong) {
                    Task { await create() }
                }
                if tooLong {
                    AppText("一条消息最多可输入 4000 个字符。", color: TripTheme.Palette.danger)
                }
            } else if !content.isEmpty {
                AppText("登录后的草稿可以提交为旅行会话。", color: TripTheme.Palette.secondaryText)
            }
            if submitted && created == nil, let error = session.errorMessage {
                AppText(error, color: TripTheme.Palette.danger)
            }
        }
        .navigationDestination(isPresented: $showsConversation) {
            if let created { TravelConversationView(conversation: created, session: session) }
        }
        .navigationTitle("旅行草稿")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private var content: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var tooLong: Bool { content.utf16.count > 4000 }

    private func create() async {
        guard !content.isEmpty, !tooLong else { return }
        submitted = true
        created = nil
        let text = content
        let key = requestID
        let firstLine = text.components(separatedBy: .newlines).first ?? text
        let title = String(firstLine.unicodeScalars.prefix(50))
        if let conversation = await session.authorized({ api, token in
            try await api.createConversation(title: title, firstMessage: text, requestID: key, using: token)
        }) {
            if requestID == key { draft = "" }
            created = conversation
            showsConversation = true
        }
    }
}
