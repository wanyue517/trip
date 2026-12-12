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
    @State private var requestingRefresh = false
    @State private var refreshJob: String?
    @State private var refreshNotice: String?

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
                            AppText(option.costLabel ?? "交通费用待核实", role: .caption,
                                    color: TripTheme.Palette.secondaryText)
                            NavigationLink("查看地图与费用") { BaselineResultView(jobID: option.sourceJobId, session: session) }
                                .buttonStyle(AppActionStyle(variant: .secondary))
                            if option.insertedPlace == nil {
                                SaveTripButton(jobID: option.sourceJobId, session: session)
                                    .id(option.sourceJobId)
                                AppButton(title: "更新\(option.mode.title)路线与费用", variant: .quiet,
                                          disabled: loading || requestingRefresh || session.isBusy) {
                                    requestingRefresh = true
                                    Task { await refresh(option.mode) }
                                }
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
            if requestingRefresh || refreshJob != nil {
                ProgressView("正在更新路线与费用")
            }
            if let refreshNotice {
                AppText(refreshNotice, role: .caption, color: TripTheme.Palette.secondaryText)
            }
        }
        .task(id: revision) { await monitor() }
    }

    private func refresh(_ mode: RouteComparisonReport.Option.Mode) async {
        defer { requestingRefresh = false }
        refreshNotice = nil
        let kind: PlanningJobKind = mode == .rail ? .rail : .driving
        let key = UUID().uuidString
        if let job = await session.authorized({ api, token in
            try await api.submitPlanningJob(intentID: intent.id, kind: kind, requestKey: key, using: token)
        }) {
            refreshJob = job.id
            revision = UUID()
        } else {
            refreshNotice = "暂时无法更新路线，请稍后重试。"
        }
    }

    private func monitor() async {
        loading = true
        defer {
            if !Task.isCancelled {
                loading = false
                if refreshJob != nil {
                    refreshJob = nil
                    refreshNotice = "暂时没有更新结果，稍后可再查。"
                }
            }
        }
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
                if let refreshJob, ready.contains(refreshJob), shown.contains(refreshJob) {
                    self.refreshJob = nil
                }
                return
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }
}
