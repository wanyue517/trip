import SwiftUI

struct ConversationGuideTurn: Decodable, Sendable {
    let state: State
    let reply: TravelMessage?
    let intent: TravelIntentSnapshot?

    enum State: String, Decodable, Sendable {
        case waiting = "WAITING_FOR_MESSAGE", asking = "ASKING", planning = "PLANNING"
        case queuedLater = "QUEUED_LATER", tooManyStops = "TOO_MANY_STOPS"
    }
}

struct ConversationRouteCards: View {
    let intent: TravelIntentSnapshot
    let session: AccountSession
    @State private var report: RouteComparisonReport?
    @State private var loading = true
    @State private var finished = false
    @State private var revision = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
            if let report, !report.options.isEmpty {
                ForEach(Array(report.options.enumerated()), id: \.offset) { entry in
                    let option = entry.element
                    AppCard {
                        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                            HStack {
                                AppText(option.strategy.title, role: .card)
                                Spacer()
                                AppTag(text: option.mode.title)
                            }
                            AppText(option.orderedStops.joined(separator: " → "))
                            AppText(option.inTransitSeconds.map(routeDuration) ?? "耗时待核实", role: .caption,
                                    color: TripTheme.Palette.secondaryText)
                            AppText(option.transportBudget?.total?.yuan ?? "交通费用待核实", role: .caption,
                                    color: TripTheme.Palette.secondaryText)
                            NavigationLink("查看路线") { BaselineResultView(jobID: option.sourceJobId, session: session) }
                                .buttonStyle(AppActionStyle(variant: .secondary))
                            if option.insertedPlace == nil {
                                SaveTripButton(jobID: option.sourceJobId, session: session)
                                    .id(option.sourceJobId)
                            }
                        }
                    }
                }
                if report.options.count > 1 {
                    NavigationLink("比较路线") { RouteComparisonView(intentID: intent.id, session: session) }
                        .buttonStyle(AppActionStyle())
                }
            } else if loading {
                ProgressView("正在查路线")
            } else if finished {
                AppText("暂时没有可用的路线。可以在聊天里调整地点或交通方式。", color: TripTheme.Palette.secondaryText)
            } else {
                AppButton(title: "刷新路线", variant: .secondary) { revision = UUID() }
            }
        }
        .task(id: revision) { await monitor() }
    }

    private func monitor() async {
        loading = true
        defer { loading = false }
        let query = PlanComparisonQuery(groupBudgetCny: nil, strictBudget: false, includeExplanation: nil)
        var shown: [String] = []
        for _ in 0..<90 {
            guard !Task.isCancelled,
                  let batch = await session.authorized({ api, token in
                      try await api.baselineBatch(intentID: intent.id, using: token)
                  }) else { return }
            let ready = batch.jobs.filter { $0.state == .succeeded || $0.state == .partial }.map(\.id)
            if ready != shown {
                if let result = await session.authorized({ api, token in
                    try await api.comparePlans(intentID: intent.id, query: query, using: token)
                }) {
                    report = result
                    shown = ready
                }
            }
            if !batch.hasRunningJobs {
                finished = !batch.jobs.isEmpty
                return
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }
}
