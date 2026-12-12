import SwiftUI
import SwiftData

struct HomeView: View {
    let ownerID: String
    let localStore: ModelContainer?
    let session: AccountSession
    let showFootprints: () -> Void
    @State private var draft = ""
    @State private var draftRequestID = UUID()
    @State private var draftContext: ModelContext?
    @State private var draftRecord: LocalDraft?
    @State private var draftStorageError = false
    @State private var speech = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AppScaffold {
            AppHeader(title: "旅行", subtitle: "规划行程，记录旅途")
            hero
            if session.user != nil {
                NavigationLink("旅行会话") { TravelHistoryView(session: session) }
                    .buttonStyle(AppActionStyle(variant: .secondary))
            }
            AppSection(title: "旅程示例") { SampleRouteCard() }
            AppSection(title: "旅行足迹") {
                AppCard {
                    VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                        AppText("还没有到访记录", role: .card)
                        AppButton(title: "查看足迹", icon: "arrow.right", variant: .quiet, action: showFootprints)
                    }
                }
            }
        }
        .navigationDestination(isPresented: $speech) {
            SpeechInputView(initialText: draft) { updated in updateDraft(updated) }
        }
        .onAppear(perform: loadDraft)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: TripTheme.Space.small))
                : AnyLayout(HStackLayout(alignment: .center, spacing: TripTheme.Space.small))
            layout {
                VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                    AppText("下一站，想去哪？", role: .headline)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("home-trip-question")
                    AppText("想到哪里、玩几天，先记下一段旅行想法。", color: TripTheme.Palette.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                AIVoiceButton { speech = true }
            }
            NavigationLink(draft.isEmpty ? "开始规划" : "继续编辑草稿") {
                DraftPreviewView(draft: $draft, requestID: $draftRequestID,
                                 storageError: $draftStorageError, session: session)
                    .onChange(of: draft) { _, value in persistDraft(value) }
            }
            .buttonStyle(AppActionStyle(variant: .primary, large: true))
        }
        .padding(TripTheme.Space.gutter)
        .background {
            RoundedRectangle(cornerRadius: TripTheme.Radius.hero).fill(TripTheme.Palette.heroWash)
                .overlay(alignment: .topTrailing) { HeroRouteDecoration().padding(.top, TripTheme.Space.small) }
                .clipShape(RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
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

    private func updateDraft(_ text: String) {
        guard draft != text else { return }
        draft = text
        persistDraft(text)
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

struct SampleRouteCard: View {
    @State private var showsRoute = false

    var body: some View {
        AppCard(padding: TripTheme.Space.gutter) {
            VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
                AppTag(text: "示例行程", positive: true)
                AppText("成都 → 乐山", role: .card)
                AppText("两站 · 周末短途", role: .caption, color: TripTheme.Palette.secondaryText)
                AppButton(title: "查看示例节点", icon: "arrow.right", variant: .secondary) {
                    showsRoute = true
                }
            }
        }
        .sheet(isPresented: $showsRoute) {
            AppSheet(title: "示例路线") {
                Label("成都", systemImage: "1.circle").font(.body)
                Label("乐山", systemImage: "2.circle").font(.body)
            }
        }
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
            AppSection(title: "路线示例") { SampleRouteCard() }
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
