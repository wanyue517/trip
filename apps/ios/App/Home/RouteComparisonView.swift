import SwiftUI

struct PlanComparisonQuery: Encodable, Sendable {
    let groupBudgetCny: Decimal?
    let strictBudget: Bool
    let includeExplanation: Bool?
}

struct RouteComparisonReport: Decodable, Sendable {
    let intentId: String
    let groupBudgetCny: Decimal?
    let strictBudget: Bool
    let baselineCount: Int
    let excludedByIntent: Int
    let excludedByBudget: Int
    let discardedInvalid: Int?
    let state: State?
    let options: [Option]
    let explanation: Explanation?

    enum State: String, Decodable, Sendable {
        case ready = "READY", partial = "PARTIAL", empty = "EMPTY"
    }

    struct Explanation: Decodable, Sendable {
        let status: Status
        let notes: [Note]

        enum Status: String, Decodable, Sendable {
            case notRequested = "NOT_REQUESTED", available = "AVAILABLE", unavailable = "UNAVAILABLE"
            case invalidOutput = "INVALID_OUTPUT", busy = "BUSY"
        }

        struct Note: Decodable, Sendable {
            let optionId: String
            let focus: Focus

            enum Focus: String, Decodable, Sendable {
                case travelTime = "TRAVEL_TIME", transportBudget = "TRANSPORT_BUDGET", unverified = "UNVERIFIED"

                var label: String {
                    switch self {
                    case .travelTime: "比较时可关注这条路线的门到门耗时。"
                    case .transportBudget: "比较时可关注这条路线已核实的全团交通费用区间。"
                    case .unverified: "比较时请留意本方案仍待核实的耗时或费用。"
                    }
                }
            }
        }
    }

    struct Option: Decodable, Sendable {
        let sourceJobId: String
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
        let referenceCosts: ReferenceCosts?

        var costLabel: String? {
            if let total = transportBudget?.total { return total.yuan }
            return referenceCosts?.label
        }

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

    struct ReferenceCosts: Decodable, Sendable {
        let lowestRailFareCny: Decimal?
        let tollsSubtotalCny: Decimal?
        let tollsComplete: Bool

        var label: String? {
            let yuan = Decimal.FormatStyle.Currency(code: "CNY")
            if let fare = lowestRailFareCny { return "最低单段票价参考 \(fare.formatted(yuan)) / 人" }
            if let tolls = tollsSubtotalCny {
                return "\(tollsComplete ? "过路费参考" : "已知分段过路费") \(tolls.formatted(yuan)) / 车"
            }
            return nil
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
    @State private var explanationRequested = false
    @State private var selectedOption = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else {
                if let error = session.errorMessage {
                    AppText(error, color: TripTheme.Palette.danger)
                }
                if let result = initialReport ?? report {
                    results(result)
                } else if session.isBusy {
                    ProgressView("正在读取路线方案")
                }
                if initialReport == nil {
                    AppDisclosure(title: "交通预算与解读") { budgetForm }
                        .padding(.vertical, TripTheme.Space.small)
                }
            }
        }
        .navigationTitle("比较路线方案")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .safeAreaInset(edge: .bottom) { selectedPlanBar }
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
                if report?.options.isEmpty == false {
                    AppButton(title: "获取路线解读", variant: .secondary, disabled: !cap.isEmpty && amount == nil) {
                        Task { await refresh(includeExplanation: true) }
                    }
                    AppText("解读使用交通方式、耗时及可用报价。", role: .caption, color: TripTheme.Palette.secondaryText)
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
        if let discarded = result.discardedInvalid, discarded > 0 {
            AppText("\(discarded) 条路线未通过校验，请重新生成对应的基准路线。")
        }
        if result.state == .partial {
            AppText("部分路线信息待核实", color: TripTheme.Palette.secondaryText)
        }
        if explanationRequested && result.explanation?.status != .available {
            AppText(result.explanation?.status == .busy ? "解读请求较多，请稍后重试。" : "暂时没有可用的路线解读。",
                    color: TripTheme.Palette.secondaryText)
        }
        if result.options.isEmpty {
            AppStateView(title: result.baselineCount == 0 ? "请先生成驾车或铁路基准路线" : "当前没有符合条件的路线",
                         icon: "map")
        } else {
            let current = min(selectedOption, result.options.count - 1)
            if result.options.count > 1 {
                if typeSize.isAccessibilitySize {
                    VStack(spacing: TripTheme.Space.small) { planSelectors(result.options, current: current) }
                } else {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: TripTheme.Space.medium) {
                            planSelectors(result.options, current: current)
                        }
                        .padding(.vertical, TripTheme.Space.xs)
                    }
                    .scrollIndicators(.hidden)
                }
                comparisonMetrics(result.options)
            }
            let focus = result.explanation?.notes.first { $0.optionId == "O\(current + 1)" }?.focus
            let option = result.options[current]
            if option.insertedPlace == nil {
                TripRouteMapPreview(jobID: option.sourceJobId, stopNames: option.orderedStops, session: session)
                    .id(option.sourceJobId)
            }
            optionCard(option, focus: focus)
        }
    }

    private func comparisonMetrics(_ options: [RouteComparisonReport.Option]) -> some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
                AppText("核心指标对比", role: .card)
                metricRow("门到门在途总耗时", options: options) { option in
                    option.inTransitSeconds.map(routeDuration) ?? "待核实"
                }
                Divider()
                metricRow("顺路停留", options: options) { option in
                    guard let place = option.insertedPlace else { return "无新增停留" }
                    return "\(place) · \(option.addedStayMinutes) 分钟"
                }
                Divider()
                metricRow("全团交通费用", options: options) { option in
                    option.transportBudget?.total?.yuan ?? "待核实"
                }
            }
        }
    }

    private func metricRow(_ title: String, options: [RouteComparisonReport.Option],
                           value: (RouteComparisonReport.Option) -> String) -> some View {
        let cells = options.map { (mode: $0.mode.title, text: value($0)) }
        return VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            AppText(title, role: .caption, color: TripTheme.Palette.secondaryText)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: TripTheme.Space.small))
                : AnyLayout(HStackLayout(alignment: .top, spacing: TripTheme.Space.small))
            layout {
                ForEach(Array(cells.enumerated()), id: \.offset) { entry in
                    VStack(alignment: .leading, spacing: TripTheme.Space.xs) {
                        AppText(entry.element.mode, role: .caption, color: TripTheme.Palette.secondaryText)
                        AppText(entry.element.text, role: .card)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private var selectedPlanBar: some View {
        if let result = initialReport ?? report, !result.options.isEmpty {
            let option = result.options[min(selectedOption, result.options.count - 1)]
            if option.insertedPlace == nil {
                SaveTripButton(jobID: option.sourceJobId, session: session)
                    .id(option.sourceJobId)
                    .padding(TripTheme.Space.medium)
                    .background(TripTheme.Palette.surface)
            }
        }
    }

    private func planSelectors(_ options: [RouteComparisonReport.Option], current: Int) -> some View {
        ForEach(Array(options.enumerated()), id: \.offset) { entry in
            let option = entry.element
            let selected = current == entry.offset
            Button { selectedOption = entry.offset } label: {
                VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                    AppText(option.mode.title, role: .caption, color: TripTheme.Palette.action)
                    AppText(option.strategy.title, role: .card)
                    AppText(option.inTransitSeconds.map { minutes($0) } ?? "耗时待核实",
                            role: .caption, color: TripTheme.Palette.secondaryText)
                    AppText(option.costLabel ?? "交通费用待核实",
                            role: .caption, color: TripTheme.Palette.secondaryText)
                }
                .padding(TripTheme.Space.medium)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(width: typeSize.isAccessibilitySize ? nil : 195)
                .background(selected ? TripTheme.Palette.actionSurface : TripTheme.Palette.surface,
                            in: RoundedRectangle(cornerRadius: TripTheme.Radius.field))
                .overlay {
                    RoundedRectangle(cornerRadius: TripTheme.Radius.field)
                        .strokeBorder(selected ? TripTheme.Palette.action : TripTheme.Palette.border)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private func optionCard(_ option: RouteComparisonReport.Option, focus: RouteComparisonReport.Explanation.Note.Focus?) -> some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                AppText("\(option.strategy.title) · \(option.mode.title)", role: .card)
                RouteStopTimeline(stops: option.orderedStops)
                Divider()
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
                    if let reference = option.referenceCosts?.label { AppText(reference) }
                    if let subtotal = option.transportBudget?.knownSubtotal { AppText("已知交通小计 \(subtotal.yuan)") }
                    let gaps = option.transportBudget?.missing ?? []
                    if gaps.contains(where: \.priceMissing) { AppText("部分交通费用待核实") }
                    if gaps.contains(where: \.quantityMissing) { AppText("费用所需人数或车辆数待确认") }
                    AppText("全团交通总费用待核实", color: TripTheme.Palette.secondaryText)
                }
                if let title = option.budgetAssessment.title {
                    AppTag(text: title, positive: option.budgetAssessment == .within)
                }
                if let focus { AppText(focus.label, role: .caption, color: TripTheme.Palette.secondaryText) }
                if option.insertedPlace == nil {
                    NavigationLink("查看路线详情") { BaselineResultView(jobID: option.sourceJobId, session: session) }
                        .buttonStyle(AppActionStyle(variant: .secondary))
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

    private func refresh(includeExplanation: Bool = false) async {
        guard session.user != nil, cap.isEmpty || amount != nil else { return }
        let query = PlanComparisonQuery(groupBudgetCny: amount, strictBudget: strict && amount != nil,
                                        includeExplanation: includeExplanation ? true : nil)
        if let result = await session.authorized({ api, token in
            try await api.comparePlans(intentID: intentID, query: query, using: token)
        }) {
            report = result
            explanationRequested = includeExplanation
        }
    }
}
