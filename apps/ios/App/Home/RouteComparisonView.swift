import SwiftUI

struct PlanComparisonQuery: Encodable, Sendable {
    let groupBudgetCny: Decimal?
    let strictBudget: Bool
}

struct RouteComparisonReport: Decodable, Sendable {
    let intentId: String
    let groupBudgetCny: Decimal?
    let strictBudget: Bool
    let baselineCount: Int
    let excludedByIntent: Int
    let excludedByBudget: Int
    let options: [Option]

    struct Option: Decodable, Sendable {
        let strategy: Strategy
        let mode: Mode
        let orderedStops: [String]
        let inTransitSeconds: Int?
        let knownTravelSeconds: Int?
        let unknownLegs: Int
        let addedStayMinutes: Int
        let timeIncludingAddedStaySeconds: Int?
        let insertedPlace: String?
        let transportBudget: Budget?
        let budgetAssessment: Assessment

        enum Mode: String, Decodable, Sendable {
            case driving = "DRIVING", rail = "RAIL"

            var title: String { self == .driving ? "驾车" : "铁路" }
        }

        enum Strategy: String, Decodable, Sendable {
            case efficiency = "EFFICIENCY", budget = "BUDGET", detour = "DETOUR"
            case alternative = "ALTERNATIVE_MODE", reference = "REFERENCE_ONLY"

            var title: String {
                switch self {
                case .efficiency: "交通耗时较短"
                case .budget: "交通费用区间较低"
                case .detour: "顺路加停"
                case .alternative: "另一种交通方式"
                case .reference: "路线参考"
                }
            }
        }

        enum Assessment: String, Decodable, Sendable {
            case none = "NO_LIMIT", within = "WITHIN_LIMIT", estimated = "ESTIMATED_WITHIN_LIMIT"
            case exceeds = "EXCEEDS_LIMIT", verification = "NEEDS_VERIFICATION"

            var title: String? {
                switch self {
                case .none: nil
                case .within: "已核实的交通费用在上限内"
                case .estimated: "按估算在上限内"
                case .exceeds: "已知交通费用超过上限"
                case .verification: "能否满足交通预算仍待核实"
                }
            }
        }
    }

    struct Budget: Decodable, Sendable {
        let knownSubtotal: PriceRange?
        let total: PriceRange?
        let missing: [Gap]
        let estimated: Bool

        struct PriceRange: Decodable, Sendable {
            let min: Decimal
            let max: Decimal

            var yuan: String {
                let format = Decimal.FormatStyle.Currency(code: "CNY")
                return min == max ? min.formatted(format) : "\(min.formatted(format)) 至 \(max.formatted(format))"
            }
        }

        struct Gap: Decodable, Sendable {
            let priceMissing: Bool
            let quantityMissing: Bool
        }
    }
}

struct RouteComparisonView: View {
    let intentID: String
    let session: AccountSession
    var initialReport: RouteComparisonReport? = nil
    @State private var report: RouteComparisonReport?
    @State private var capText = ""
    @State private var strict = false

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else {
                if initialReport == nil { budgetForm }
                if let error = session.errorMessage {
                    AppText(error, color: TripTheme.Palette.danger)
                }
                if let result = initialReport ?? report {
                    results(result)
                } else if session.isBusy {
                    ProgressView("正在读取路线方案")
                }
            }
        }
        .navigationTitle("比较路线方案")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { if initialReport == nil && report == nil { await refresh() } }
    }

    private var budgetForm: some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                AppInput(title: "全团交通预算上限（元）", placeholder: "选填", value: $capText,
                         error: cap.isEmpty || amount != nil ? nil : "请输入 0 至 1000 万元，最多两位小数。",
                         keyboard: .decimalPad)
                AppSwitch(title: "排除已核实超预算的方案", isOn: $strict)
                    .disabled(amount == nil)
                AppButton(title: "刷新比较", loading: session.isBusy, disabled: !cap.isEmpty && amount == nil) {
                    Task { await refresh() }
                }
            }
        }
        .disabled(session.isBusy)
        .onChange(of: capText) { _, _ in
            if amount == nil { strict = false }
        }
    }

    @ViewBuilder
    private func results(_ result: RouteComparisonReport) -> some View {
        if let cap = result.groupBudgetCny {
            let label = result.strictBudget ? "，已核实超预算的方案已排除" : ""
            AppText("本次全团交通预算上限 \(cap.formatted(.currency(code: "CNY")))\(label)",
                    color: TripTheme.Palette.secondaryText)
        }
        if result.excludedByIntent > 0 {
            AppText("已排除 \(result.excludedByIntent) 条与避开地点冲突的路线。")
        }
        if result.excludedByBudget > 0 {
            AppText("已排除 \(result.excludedByBudget) 条已核实超预算的路线。")
        }
        if result.options.isEmpty {
            AppStateView(title: result.baselineCount == 0 ? "请先生成驾车或铁路基准路线" : "当前没有符合条件的路线",
                         icon: "map")
        } else {
            ForEach(Array(result.options.enumerated()), id: \.offset) { entry in
                optionCard(entry.element)
            }
        }
    }

    private func optionCard(_ option: RouteComparisonReport.Option) -> some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                AppText("\(option.strategy.title) · \(option.mode.title)", role: .card)
                AppText(option.orderedStops.joined(separator: " → "))
                if let seconds = option.inTransitSeconds {
                    AppText("门到门交通参考 \(minutes(seconds))")
                } else {
                    if let seconds = option.knownTravelSeconds { AppText("已知分段合计 \(minutes(seconds))") }
                    AppText("\(option.unknownLegs) 段交通耗时待核实", color: TripTheme.Palette.secondaryText)
                }
                if let place = option.insertedPlace, let seconds = option.timeIncludingAddedStaySeconds {
                    AppText("\(place) 停留 \(option.addedStayMinutes) 分钟 · 含停留共 \(minutes(seconds))")
                }
                if let total = option.transportBudget?.total {
                    AppText("全团交通\(option.transportBudget?.estimated == true ? "估算" : "参考") \(total.yuan)")
                } else {
                    if let subtotal = option.transportBudget?.knownSubtotal { AppText("已知交通小计 \(subtotal.yuan)") }
                    let gaps = option.transportBudget?.missing ?? []
                    if gaps.contains(where: \.priceMissing) { AppText("部分交通费用待核实") }
                    if gaps.contains(where: \.quantityMissing) { AppText("费用所需人数或车辆数待确认") }
                    AppText("全团交通总费用待核实", color: TripTheme.Palette.secondaryText)
                }
                if let title = option.budgetAssessment.title {
                    AppTag(text: title, positive: option.budgetAssessment == .within)
                }
            }
        }
    }

    private var cap: String { capText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var amount: Decimal? {
        let separator = Locale.current.decimalSeparator ?? "."
        let normalized = cap.replacingOccurrences(of: separator, with: ".")
        guard normalized.range(of: #"^[0-9]{1,8}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value <= 10_000_000 else { return nil }
        return value
    }

    private func minutes(_ seconds: Int) -> String { "\((seconds + 59) / 60) 分钟" }

    private func refresh() async {
        guard session.user != nil, cap.isEmpty || amount != nil else { return }
        let query = PlanComparisonQuery(groupBudgetCny: amount, strictBudget: strict && amount != nil)
        if let result = await session.authorized({ api, token in
            try await api.comparePlans(intentID: intentID, query: query, using: token)
        }) {
            report = result
        }
    }
}
