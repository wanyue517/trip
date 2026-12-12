import SwiftUI

struct BaselinePlans: Decodable, Sendable {
    let list: [Plan]

    struct Plan: Decodable, Sendable {
        let route: Route
    }

    struct Route: Decodable, Sendable {
        let stops: [Stop]
        let legs: [Leg]
        let knownTravelSeconds: Int?
        let doorToDoorSeconds: Int?
        let unknownLegCount: Int
        let transportBudget: TransportBudget?
    }

    struct TransportBudget: Decodable, Sendable {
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
                summary(route)
                NavigationLink("评估顺路地点") {
                    DetourReviewView(jobID: jobID, route: route, session: session)
                }
                .buttonStyle(AppActionStyle(variant: .secondary))
                .disabled(session.isBusy)
                ForEach(route.legs) { leg in segment(leg, stops: route.stops) }
            } else if loaded {
                AppStateView(title: "暂无路线结果", icon: "map")
            } else if let error = session.errorMessage {
                AppText(error, color: TripTheme.Palette.danger)
                AppButton(title: "重新读取", variant: .secondary, disabled: session.isBusy) { Task { await load() } }
            } else {
                ProgressView("正在读取基准路线")
            }
        }
        .navigationTitle("基准路线")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { if !loaded { await load() } }
    }

    private func summary(_ route: BaselinePlans.Route) -> some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                AppText("路线节点", role: .section)
                RouteStopTimeline(stops: route.stops.map(\.name))
                Divider()
                if let total = route.doorToDoorSeconds {
                    AppText("门到门总耗时约 \(minutes(total))")
                } else {
                    AppText("\(route.unknownLegCount) 段耗时待核实")
                    if let subtotal = route.knownTravelSeconds { AppText("已估算分段小计约 \(minutes(subtotal))") }
                }
                if let missing = route.transportBudget?.missing.filter(\.priceMissing).count, missing > 0 {
                    AppText("\(missing) 段交通费用待核实。", role: .caption, color: TripTheme.Palette.secondaryText)
                } else if route.transportBudget == nil {
                    AppText("交通费用待核实。", role: .caption, color: TripTheme.Palette.secondaryText)
                }
                AppText("停留时长和出行日期的班次待核实。", role: .caption, color: TripTheme.Palette.secondaryText)
            }
        }
    }

    private func segment(_ leg: BaselinePlans.Leg, stops: [BaselinePlans.Stop]) -> some View {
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

    private func load() async {
        if let response = await session.authorized({ api, token in
            try await api.baselinePlans(jobID: jobID, using: token)
        }) {
            route = response.list.first?.route
            loaded = true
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
