import SwiftUI

struct DetourQuery: Encodable, Sendable {
    let candidates: [String]
    let stayMinutes: Int
    let lockedLegs: [Int]
}

struct DetourReport: Decodable, Sendable {
    let proposals: [Proposal]
    let comparison: RouteComparisonReport?

    struct Proposal: Decodable, Sendable {
        let name: String
        let status: Status
        let from: Int?
        let to: Int?
        let baselineSeconds: Int?
        let insertedSeconds: Int?
        let detourSeconds: Int?
        let stayMinutes: Int
        let extraWithStaySeconds: Int?
        let indicativeScore: Int?

        enum Status: String, Decodable, Sendable {
            case within = "WITHIN_DETOUR_LIMIT", over = "OVER_DETOUR_LIMIT"
            case duplicate = "DUPLICATE", excluded = "EXCLUDED", place = "PLACE_UNRESOLVED"
            case outside = "OUTSIDE_CORRIDOR", locked = "LOCKED", baseline = "BASELINE_UNVERIFIED"
            case transport = "TRANSPORT_UNVERIFIED", queryLimit = "QUERY_LIMIT"

            var label: String {
                switch self {
                case .within: "绕行耗时在阈值内"
                case .over: "绕行耗时超过阈值"
                case .duplicate: "与原路线或其他候选重复"
                case .excluded: "与避开地点的要求冲突"
                case .place: "地点待核实，请补充城市或完整名称"
                case .outside: "位于基准路线的预筛范围外"
                case .locked: "附近分段已锁定"
                case .baseline: "原路线分段耗时待核实"
                case .transport: "插入后的交通耗时待核实"
                case .queryLimit: "本次未完成，请减少地点后重试"
                }
            }
        }
    }
}

struct DetourReviewView: View {
    let jobID: String
    let route: BaselinePlans.Route
    let session: AccountSession
    @State private var names = ""
    @State private var stay = "60"
    @State private var locks = Set<Int>()
    @State private var report: DetourReport?

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else {
                AppHeader(title: "顺路候选")
                form
                if let error = session.errorMessage {
                    AppText(error, color: TripTheme.Palette.danger)
                }
                if let report {
                    AppText("每个地点单独与基准路线比较。出行日期的班次和费用仍待核实。",
                            color: TripTheme.Palette.secondaryText)
                    ForEach(Array(report.proposals.enumerated()), id: \.offset) { entry in
                        proposal(entry.element)
                    }
                    if let comparison = report.comparison {
                        NavigationLink("比较基准与顺路方案") {
                            RouteComparisonView(intentID: comparison.intentId, session: session, initialReport: comparison)
                        }
                        .buttonStyle(AppActionStyle(variant: .secondary))
                    }
                }
            }
        }
        .navigationTitle("评估顺路地点")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onChange(of: names) { _, _ in report = nil }
        .onChange(of: stay) { _, _ in report = nil }
        .onChange(of: locks) { _, _ in report = nil }
    }

    private var form: some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
                AppTextArea(title: "候选地点", placeholder: "每行一个地点，最多八个",
                            value: $names, error: invalidNames ? "最多八个地点，每个不超过 120 个字符。" : nil)
                AppInput(title: "每个地点停留分钟", placeholder: "15–720", value: $stay,
                         error: validStay ? nil : "请输入 15 到 720 分钟。", keyboard: .numberPad)
                AppDisclosure(title: "锁定不插入的分段") {
                    VStack(spacing: TripTheme.Space.xs) {
                        ForEach(route.legs) { leg in
                            if let title = legTitle(leg.from, leg.to) {
                                AppChoice(title: title, kind: .checkbox, selected: locks.contains(leg.from)) {
                                    if locks.contains(leg.from) { locks.remove(leg.from) } else { locks.insert(leg.from) }
                                }
                            }
                        }
                    }
                }
                AppText("评估时会向高德查询输入的地点和相邻交通。",
                        role: .caption, color: TripTheme.Palette.secondaryText)
                AppButton(title: "查询并评估", loading: session.isBusy,
                          disabled: candidates.isEmpty || invalidNames || !validStay) {
                    Task { await evaluate() }
                }
            }
        }
        .disabled(session.isBusy)
    }

    private var candidates: [String] {
        names.split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var invalidNames: Bool { candidates.count > 8 || candidates.contains { $0.utf16.count > 120 } }
    private var stayMinutes: Int? { Int(stay.trimmingCharacters(in: .whitespacesAndNewlines)) }
    private var validStay: Bool { stayMinutes.map { (15...720).contains($0) } ?? false }

    private func proposal(_ proposal: DetourReport.Proposal) -> some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                AppText(proposal.name, role: .card)
                AppTag(text: proposal.status.label, positive: proposal.status == .within)
                if let from = proposal.from, let to = proposal.to, let title = legTitle(from, to) {
                    AppText(title, color: TripTheme.Palette.secondaryText)
                }
                if let baseline = proposal.baselineSeconds, let inserted = proposal.insertedSeconds {
                    AppText("本次查询原段 \(minutes(baseline)) · 插入后 \(minutes(inserted))")
                }
                if let delta = proposal.detourSeconds, let withStay = proposal.extraWithStaySeconds {
                    AppText("在途变化 \(signedMinutes(delta)) · 停留 \(proposal.stayMinutes) 分钟")
                    AppText("计入停留后变化 \(signedMinutes(withStay))")
                }
                if let score = proposal.indicativeScore {
                    AppText("参考评分 \(score) / 100，仅有交通效率数据。", role: .caption,
                            color: TripTheme.Palette.secondaryText)
                }
            }
        }
    }

    private func legTitle(_ from: Int, _ to: Int) -> String? {
        guard route.stops.indices.contains(from), route.stops.indices.contains(to) else { return nil }
        return "\(route.stops[from].name) → \(route.stops[to].name)"
    }

    private func minutes(_ seconds: Int) -> String { "\((seconds + 59) / 60) 分钟" }

    private func signedMinutes(_ seconds: Int) -> String {
        seconds < 0 ? "减少 " + minutes(-seconds) : "增加 " + minutes(seconds)
    }

    private func evaluate() async {
        guard let stayMinutes, validStay, !invalidNames, !candidates.isEmpty else { return }
        let query = DetourQuery(candidates: candidates, stayMinutes: stayMinutes, lockedLegs: locks.sorted())
        if let result = await session.authorized({ api, token in
            try await api.evaluateDetours(jobID: jobID, query: query, using: token)
        }) {
            report = result
        }
    }
}
