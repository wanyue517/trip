import SwiftUI

struct CurrentTravelIntent: Decodable, Sendable {
    let intent: TravelIntentSnapshot?
}

struct TravelIntentSnapshot: Decodable, Sendable {
    let id: String
    let version: Int
    let status: Status
    let details: TravelIntentDetails

    enum Status: String, Decodable, Sendable { case draft = "DRAFT", confirmed = "CONFIRMED" }
}

struct TravelIntentDetails: Codable, Equatable, Sendable {
    var origin: String?
    var destination: String?
    var startDate: String?
    var endDate: String?
    var days: Int?
    var mustVisit: [String]
    var excluded: [String]

    private enum CodingKeys: String, CodingKey {
        case origin, destination, startDate, endDate, days, mustVisit, excluded
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(origin, forKey: .origin)
        try fields.encode(destination, forKey: .destination)
        try fields.encode(startDate, forKey: .startDate)
        try fields.encode(endDate, forKey: .endDate)
        try fields.encode(days, forKey: .days)
        try fields.encode(mustVisit, forKey: .mustVisit)
        try fields.encode(excluded, forKey: .excluded)
    }
}

struct TravelIntentReviewView: View {
    let conversationID: String
    let session: AccountSession
    var onConfirmed: ((TravelIntentSnapshot) -> Void)? = nil
    @State private var snapshot: TravelIntentSnapshot?
    @State private var form = IntentForm()
    @State private var loaded = false
    @State private var hasChanges = false
    @State private var confirmsModel = false
    @State private var showPlans = false
    @State private var generateOnOpen = false

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else {
                if let message = session.errorMessage {
                    AppText(message, color: TripTheme.Palette.danger)
                    AppButton(title: "重新读取已保存的意图", variant: .quiet,
                              disabled: session.isBusy) { Task { await load(preservingEdits: hasChanges) } }
                }
                AppCard {
                    VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                        AppButton(title: "用模型提取", icon: "sparkles", variant: .ai,
                                  disabled: !loaded || session.isBusy || hasChanges) { confirmsModel = true }
                        AppButton(title: "准备手动填写", variant: .quiet,
                                  disabled: !loaded || session.isBusy) {
                            Task { await prepare(.manual) }
                        }
                    }
                }
                if let snapshot {
                    details(snapshot)
                } else if session.isBusy {
                    ProgressView("正在准备旅行意图")
                }
            }
        }
        .navigationTitle("核对旅行意图")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $showPlans) {
            if let snapshot, snapshot.status == .confirmed {
                AllRoutePlansView(intent: snapshot, session: session, generateOnOpen: generateOnOpen)
            }
        }
        .task { if !loaded { await load() } }
        .onChange(of: form) { _, newValue in
            hasChanges = snapshot.map { newValue != IntentForm(details: $0.details) } ?? false
        }
        .confirmationDialog("将近期旅行消息发送给配置的模型服务？", isPresented: $confirmsModel,
                            titleVisibility: .visible) {
            Button("提取旅行意图") { Task { await prepare(.model) } }
        }
    }

    private func details(_ snapshot: TravelIntentSnapshot) -> some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
                AppTag(text: snapshot.status == .confirmed && !hasChanges ? "已确认" : "待确认",
                       positive: snapshot.status == .confirmed && !hasChanges)
                AppSection(title: "出发与到达") {
                    AppInput(title: "出发地", placeholder: "例如成都", value: $form.origin)
                    AppInput(title: "目的地", placeholder: "例如乐山", value: $form.destination)
                }
                AppSection(title: "旅行日期") {
                    AppInput(title: "出发日期", placeholder: "YYYY-MM-DD", value: $form.startDate)
                    AppInput(title: "结束日期", placeholder: "YYYY-MM-DD", value: $form.endDate)
                    AppInput(title: "旅行天数", placeholder: "日期未定时可填写", value: $form.days, keyboard: .numberPad)
                }
                AppSection(title: "地点要求") {
                    AppTextArea(title: "必去地点", placeholder: "每行一个地点，按到访顺序填写", value: $form.mustVisit)
                    AppTextArea(title: "避开的地点", placeholder: "每行一个地点", value: $form.excluded)
                }
                if snapshot.status == .confirmed && !hasChanges {
                    AppButton(title: "查看全部规划") {
                        generateOnOpen = false
                        showPlans = true
                    }
                    AppDisclosure(title: "分项交通参考") {
                        VStack(spacing: TripTheme.Space.small) {
                            NavigationLink("地点与交通参考") { TravelReferenceView(intentID: snapshot.id, session: session) }
                            NavigationLink("驾车基准路线") {
                                PlanningProgressView(intentID: snapshot.id, session: session, kind: .driving)
                            }
                            NavigationLink("铁路基准路线") {
                                PlanningProgressView(intentID: snapshot.id, session: session, kind: .rail)
                            }
                        }
                        .buttonStyle(AppActionStyle(variant: .secondary))
                    }
                } else {
                    AppButton(title: "确认条件并生成方案", loading: session.isBusy, disabled: !form.canConfirm) {
                        Task { await confirm(snapshot.id) }
                    }
                    AppText("生成交通路线时会向高德查询这些地点。", role: .caption, color: TripTheme.Palette.secondaryText)
                }
            }
        }
        .disabled(session.isBusy)
    }

    private func load(preservingEdits: Bool = false) async {
        if let result = await session.authorized({ api, token in
            try await api.currentIntent(conversationID: conversationID, using: token)
        }) {
            snapshot = result.intent
            if !preservingEdits {
                form = result.intent.map { IntentForm(details: $0.details) } ?? IntentForm()
            }
            hasChanges = form != (result.intent.map { IntentForm(details: $0.details) } ?? IntentForm())
            loaded = true
        }
    }

    private func prepare(_ mode: AccountAPI.IntentMode) async {
        let base = snapshot?.version ?? 0
        let preserveEdits = mode == .manual && hasChanges
        if let proposal = await session.authorized({ api, token in
            try await api.prepareIntent(conversationID: conversationID, baseVersion: base, mode: mode, using: token)
        }) {
            if preserveEdits {
                snapshot = proposal
                hasChanges = form != IntentForm(details: proposal.details)
            } else {
                show(proposal)
            }
        }
    }

    private func confirm(_ id: String) async {
        let fields = form.details
        if let confirmed = await session.authorized({ api, token in
            try await api.confirmIntent(snapshotID: id, details: fields, using: token)
        }) {
            show(confirmed)
            onConfirmed?(confirmed)
            generateOnOpen = true
            showPlans = true
        }
    }

    private func show(_ updated: TravelIntentSnapshot) {
        snapshot = updated
        form = IntentForm(details: updated.details)
        hasChanges = false
    }

    private struct IntentForm: Equatable {
        var origin = ""
        var destination = ""
        var startDate = ""
        var endDate = ""
        var days = ""
        var mustVisit = ""
        var excluded = ""

        init() {}

        init(details: TravelIntentDetails) {
            origin = details.origin ?? ""
            destination = details.destination ?? ""
            startDate = details.startDate ?? ""
            endDate = details.endDate ?? ""
            if let count = details.days { days = String(count) }
            mustVisit = details.mustVisit.joined(separator: "\n")
            excluded = details.excluded.joined(separator: "\n")
        }

        var details: TravelIntentDetails {
            TravelIntentDetails(origin: clean(origin), destination: clean(destination),
                                startDate: clean(startDate), endDate: clean(endDate), days: clean(days).flatMap { Int($0) },
                                mustVisit: lines(mustVisit), excluded: lines(excluded))
        }

        var canConfirm: Bool {
            let value = details
            let hasDates = value.startDate != nil && value.endDate != nil
            let noDates = value.startDate == nil && value.endDate == nil
            let validDays = value.days.map { (1...365).contains($0) } ?? (clean(days) == nil)
            return value.origin != nil && value.destination != nil && validDays
                && (hasDates || (noDates && value.days != nil))
        }

        private func clean(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        private func lines(_ value: String) -> [String] {
            value.split(whereSeparator: { $0.isNewline }).compactMap { clean(String($0)) }
        }
    }
}
