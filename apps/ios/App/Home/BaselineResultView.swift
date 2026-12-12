import SwiftUI

struct BaselinePlans: Decodable, Sendable {
    let list: [Plan]

    struct Plan: Decodable, Sendable {
        let route: Route
    }

    struct Route: Decodable, Sendable {
        let mode: RouteComparisonReport.Option.Mode
        let stops: [Stop]
        let legs: [Leg]
        let knownTravelSeconds: Int?
        let doorToDoorSeconds: Int?
        let unknownLegCount: Int
        let transportBudget: TransportBudget?
    }

    struct TransportBudget: Decodable, Sendable {
        let total: RouteComparisonReport.Budget.PriceRange?
        let missing: [Gap]
        struct Gap: Decodable, Sendable {
            let priceMissing: Bool
            let quantityMissing: Bool
        }
    }

    struct Stop: Decodable, Sendable {
        let name: String
        let resolution: TravelReferenceReport.Resolution.Status
        let excluded: Bool
        let place: TravelReferenceReport.Place?
    }

    struct Leg: Decodable, Sendable, Identifiable {
        let from: Int
        let to: Int
        let status: Status
        let reference: TravelReferenceReport.Transport?
        let accessSeconds: Int?
        let egressSeconds: Int?
        let boardingSeconds: Int?
        let doorToDoorSeconds: Int?

        var id: Int { from }

        enum Status: String, Decodable, Sendable {
            case estimated = "ESTIMATED", sameLocation = "SAME_LOCATION", unresolved = "PLACE_UNRESOLVED"
            case excluded = "EXCLUDED_STOP", durationUnverified = "DURATION_UNVERIFIED"

            var label: String {
                switch self {
                case .estimated: "门到门估算"
                case .sameLocation: "同一地点，段间无需移动"
                case .unresolved: "需核对地点"
                case .excluded: "与避开地点的要求冲突"
                case .durationUnverified: "耗时待核实"
                }
            }
        }
    }
}

struct BaselineResultView: View {
    let jobID: String
    let session: AccountSession
    @State private var route: BaselinePlans.Route?
    @State private var loaded = false

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else if let route {
                AppCard { BaselineRouteSummary(route: route) }
                TripRouteMap(route: route)
                AppSection(title: "城际分段与城市停留") {
                    ForEach(route.legs) { leg in BaselineRouteSegment(leg: leg, stops: route.stops) }
                }
            } else if loaded {
                AppStateView(title: "暂无路线结果", icon: "map")
            } else if let error = session.errorMessage {
                AppText(error, color: TripTheme.Palette.danger)
                AppButton(title: "重新读取", variant: .secondary, disabled: session.isBusy) { Task { await load() } }
            } else {
                ProgressView("正在读取基准路线")
            }
        }
        .navigationTitle("路线详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            if let route, session.user != nil {
                VStack(spacing: TripTheme.Space.small) {
                    if !route.stops.contains(where: \.excluded) {
                        SaveTripButton(jobID: jobID, session: session)
                    }
                    NavigationLink("评估顺路地点") { DetourReviewView(jobID: jobID, route: route, session: session) }
                        .buttonStyle(AppActionStyle(variant: .secondary))
                }
                .padding(TripTheme.Space.medium)
                .background(TripTheme.Palette.surface)
            }
        }
        .task { if !loaded { await load() } }
    }

    private func load() async {
        if let response = await session.authorized({ api, token in
            try await api.baselinePlans(jobID: jobID, using: token)
        }) {
            route = response.list.first?.route
            loaded = true
        }
    }
}

struct BaselineRouteSummary: View {
    let route: BaselinePlans.Route

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            AppText(route.stops.map(\.name).joined(separator: " → "), role: .section)
            if let total = route.doorToDoorSeconds {
                AppText("门到门总耗时约 \(routeDuration(total))")
            } else {
                AppText("\(route.unknownLegCount) 段耗时待核实")
                if let subtotal = route.knownTravelSeconds { AppText("已估算分段小计约 \(routeDuration(subtotal))") }
            }
            if let total = route.transportBudget?.total {
                AppText("交通费用参考 \(total.yuan)", role: .caption, color: TripTheme.Palette.secondaryText)
            } else if let missing = route.transportBudget?.missing.filter(\.priceMissing).count, missing > 0 {
                AppText("\(missing) 段交通费用待核实。", role: .caption, color: TripTheme.Palette.secondaryText)
            } else {
                AppText("交通费用待核实。", role: .caption, color: TripTheme.Palette.secondaryText)
            }
            if route.mode == .rail {
                AppText("出行日期的班次待核实。", role: .caption, color: TripTheme.Palette.secondaryText)
            }
        }
    }
}

struct BaselineRouteSegment: View {
    let leg: BaselinePlans.Leg
    let stops: [BaselinePlans.Stop]

    var body: some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                if stops.indices.contains(leg.from), stops.indices.contains(leg.to) {
                    AppText("\(stops[leg.from].name) → \(stops[leg.to].name)", role: .card)
                }
                AppText(leg.status.label, color: TripTheme.Palette.secondaryText)
                if let reference = leg.reference {
                    if let duration = reference.durationSeconds { AppText("高德方案约 \(minutes(duration))") }
                    if let reason = reference.reason { AppText(reason.label, role: .caption) }
                    if !reference.trainNumbers.isEmpty {
                        AppText("参考车次 \(reference.trainNumbers.joined(separator: "、"))")
                    }
                    TransportCostReference(transport: reference)
                    if reference.tollCny == nil && reference.railFares?.isEmpty != false {
                        AppText("分段费用待核实", role: .caption, color: TripTheme.Palette.secondaryText)
                    }
                    Link("高德接口说明", destination: reference.sourceUrl)
                }
                if let access = leg.accessSeconds, access > 0,
                   let egress = leg.egressSeconds {
                    AppText("上车和停车接驳分别预留 \(minutes(access)) 与 \(minutes(egress))")
                }
                if let boarding = leg.boardingSeconds, boarding > 0 {
                    AppText("额外预留进站时间 \(minutes(boarding))")
                }
                if let estimated = leg.doorToDoorSeconds, leg.status == .estimated {
                    AppText("该段共约 \(minutes(estimated))")
                }
            }
        }
    }

    private func minutes(_ seconds: Int) -> String { "\((seconds + 59) / 60) 分钟" }
}

struct RouteSchematic: View {
    let title: String
    let stops: [String]

    var body: some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
                Label(title, systemImage: "map")
                    .font(.headline)
                    .foregroundStyle(TripTheme.Palette.action)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(stops.enumerated()), id: \.offset) { entry in
                            VStack(spacing: TripTheme.Space.small) {
                                Text(String(entry.offset + 1))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(TripTheme.Palette.surface)
                                    .padding(TripTheme.Space.small)
                                    .background(TripTheme.Palette.action, in: Circle())
                                    .accessibilityHidden(true)
                                AppText(entry.element, role: .caption)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, TripTheme.Space.small)
                            .frame(minWidth: 84, maxWidth: 130)
                            .background(alignment: .topTrailing) {
                                if entry.offset < stops.count - 1 {
                                    Capsule()
                                        .fill(TripTheme.Palette.action.opacity(0.35))
                                        .frame(width: 40, height: 2)
                                        .offset(x: 18, y: 16)
                                }
                            }
                        }
                    }
                    .padding(TripTheme.Space.medium)
                }
                .scrollIndicators(.hidden)
                .background(TripTheme.Palette.heroWash, in: RoundedRectangle(cornerRadius: TripTheme.Radius.field))
                AppText("路线节点示意", role: .caption, color: TripTheme.Palette.secondaryText)
            }
        }
    }
}

struct RouteStopTimeline: View {
    let stops: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.offset) { entry in
                HStack(spacing: TripTheme.Space.medium) {
                    Image(systemName: entry.offset == 0 ? "circle.fill" : entry.offset == stops.count - 1 ? "mappin.circle.fill" : "circle")
                        .foregroundStyle(TripTheme.Palette.action)
                        .font(.caption)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    AppText(entry.element)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, TripTheme.Space.xs)
                if entry.offset < stops.count - 1 {
                    Rectangle()
                        .fill(TripTheme.Palette.action.opacity(0.24))
                        .frame(width: 1, height: 12)
                        .padding(.leading, 8.5)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
