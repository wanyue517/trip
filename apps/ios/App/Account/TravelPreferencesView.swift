import SwiftUI

struct TravelPreferences: Codable, Equatable, Sendable {
    var homeCity: String
    var budget: Budget
    var excludedTransport: [Transport]
    var pace: Pace

    static let defaults = Self(homeCity: "", budget: .unspecified, excludedTransport: [], pace: .unspecified)

    func changes(from saved: Self) -> Patch {
        Patch(homeCity: homeCity == saved.homeCity ? nil : homeCity,
              budget: budget == saved.budget ? nil : budget,
              excludedTransport: Set(excludedTransport) == Set(saved.excludedTransport) ? nil : excludedTransport,
              pace: pace == saved.pace ? nil : pace)
    }

    struct Patch: Codable, Sendable {
        let homeCity: String?
        let budget: Budget?
        let excludedTransport: [Transport]?
        let pace: Pace?

        var isEmpty: Bool { homeCity == nil && budget == nil && excludedTransport == nil && pace == nil }
    }

    enum Budget: String, Codable, CaseIterable, Sendable {
        case unspecified = "UNSPECIFIED", economy = "ECONOMY", balanced = "BALANCED", comfort = "COMFORT"

        var title: String {
            switch self {
            case .unspecified: "不限"
            case .economy: "省钱"
            case .balanced: "适中"
            case .comfort: "舒适"
            }
        }
    }

    enum Pace: String, Codable, CaseIterable, Sendable {
        case unspecified = "UNSPECIFIED", relaxed = "RELAXED", balanced = "BALANCED", packed = "PACKED"

        var title: String {
            switch self {
            case .unspecified: "不限"
            case .relaxed: "轻松"
            case .balanced: "均衡"
            case .packed: "紧凑"
            }
        }
    }

    enum Transport: String, Codable, CaseIterable, Sendable {
        case driving = "DRIVING", rail = "RAIL", flight = "FLIGHT", coach = "COACH", ferry = "FERRY"

        var title: String {
            switch self {
            case .driving: "自驾"
            case .rail: "铁路"
            case .flight: "飞机"
            case .coach: "长途客车"
            case .ferry: "轮渡"
            }
        }
    }
}

struct TravelPreferencesView: View {
    let session: AccountSession
    var onSaved: ((TravelPreferences) -> Void)? = nil
    var embedded = false
    @State private var saved: TravelPreferences?
    @State private var draft = TravelPreferences.defaults
    @State private var didSave = false
    @State private var attemptedLoad = false

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                AppScaffold { content }
                    .navigationTitle("旅行偏好")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.visible, for: .navigationBar)
            }
        }
        .task { await load() }
    }

    @ViewBuilder private var content: some View {
        if let saved, session.user != nil {
            form(changes: draft.changes(from: saved))
        } else if session.user != nil && (!attemptedLoad || session.isBusy) {
            ProgressView("正在读取旅行偏好")
        } else if session.user != nil {
            AppButton(title: "重试读取偏好", variant: .secondary) { Task { await load() } }
        }
        if let message = session.errorMessage {
            AppText(message, color: TripTheme.Palette.danger)
        }
    }

    private func form(changes: TravelPreferences.Patch) -> some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
            AppCard {
                VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
                    if embedded { AppText("旅行偏好", role: .section).accessibilityAddTraits(.isHeader) }
                    AppInput(title: "常用出发城市", placeholder: "例如成都", value: $draft.homeCity,
                             error: cityTooLong ? "最多可输入 80 个字符" : nil)
                    AppSection(title: "预算偏好") {
                        AppSegmented(options: TravelPreferences.Budget.allCases, title: { $0.title },
                                     selection: $draft.budget)
                    }
                    AppSection(title: "旅行节奏") {
                        AppSegmented(options: TravelPreferences.Pace.allCases, title: { $0.title },
                                     selection: $draft.pace)
                    }
                    AppSection(title: "避免的交通方式") {
                        VStack(spacing: TripTheme.Space.xs) {
                            ForEach(TravelPreferences.Transport.allCases, id: \.self) { option in
                                let selected = draft.excludedTransport.contains(option)
                                AppChoice(title: option.title, kind: .checkbox, selected: selected) {
                                    if selected {
                                        draft.excludedTransport.removeAll { $0 == option }
                                    } else {
                                        draft.excludedTransport.append(option)
                                    }
                                }
                            }
                        }
                    }
                }
                .disabled(session.isBusy)
            }
            AppButton(title: "保存旅行偏好", loading: session.isBusy, disabled: changes.isEmpty || cityTooLong) {
                Task {
                    if let updated = await session.preferences(patch: changes) {
                        saved = updated
                        draft = updated
                        didSave = true
                        onSaved?(updated)
                    }
                }
            }
            if didSave && changes.isEmpty {
                AppText("旅行偏好已保存", color: TripTheme.Palette.success)
            }
        }
    }

    private var cityTooLong: Bool { draft.homeCity.utf16.count > 80 }

    private func load() async {
        if let initial = await session.preferences() {
            saved = initial
            draft = initial
        }
        attemptedLoad = true
    }
}
