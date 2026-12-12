import SwiftUI

struct BaselineBatch: Decodable, Sendable {
    let driving: PlanningJob?
    let rail: PlanningJob?

    var jobs: [PlanningJob] { [driving, rail].compactMap { $0 } }
    var hasRunningJobs: Bool { jobs.contains { !$0.state.terminal } }
}

struct AllRoutePlansView: View {
    let intent: TravelIntentSnapshot
    let session: AccountSession
    var generateOnOpen = false
    @State private var batch: BaselineBatch?
    @State private var report: RouteComparisonReport?
    @State private var selection = 0
    @State private var revision = UUID()
    @State private var requestKey = UUID()
    @State private var submitting = false
    @State private var stalled = false
    @State private var startedAutomatically = false

    var body: some View {
        AppScaffold {
            if let error = session.errorMessage {
                AppText(error, color: TripTheme.Palette.danger)
            }
            if let report, !report.options.isEmpty {
                let current = report.options[min(selection, report.options.count - 1)]
                TripRouteMapPreview(jobID: current.sourceJobId, stopNames: current.orderedStops, session: session)
                    .id(current.sourceJobId)
                ForEach(Array(report.options.enumerated()), id: \.offset) { entry in
                    planCard(entry.element, index: entry.offset)
                }
            } else if batch?.hasRunningJobs == true || submitting {
                AppCard { ProgressView("正在生成路线") }
            } else if let batch, !batch.jobs.isEmpty {
                AppStateView(title: "暂时没有可比较的路线", icon: "map")
            }
            if let batch {
                jobLinks(batch)
            }
            if stalled {
                AppButton(title: "刷新规划进度", variant: .secondary) { revision = UUID() }
            } else if batch == nil, session.errorMessage == nil {
                ProgressView("正在读取路线")
            }
        }
        .navigationTitle("全部规划")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if let report, !report.options.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        RouteComparisonView(intentID: intent.id, session: session)
                    } label: {
                        Label("比较路线", systemImage: "arrow.left.arrow.right")
                            .labelStyle(.iconOnly)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { footer }
        .task(id: revision) { await monitor() }
    }

    @ViewBuilder private var footer: some View {
        if let report, !report.options.isEmpty {
            HStack(spacing: TripTheme.Space.medium) {
                let current = report.options[min(selection, report.options.count - 1)]
                AppText(current.strategy.title, role: .caption, color: TripTheme.Palette.secondaryText)
                NavigationLink("对比差异") {
                    RouteComparisonView(intentID: intent.id, session: session)
                }
                .buttonStyle(AppActionStyle())
            }
            .padding(TripTheme.Space.medium)
            .background(TripTheme.Palette.surface)
        } else if let batch, !batch.hasRunningJobs,
                  batch.jobs.count < 2 || batch.jobs.contains(where: { $0.state == .failed || $0.state == .canceled }) {
            AppButton(title: batch.jobs.isEmpty ? "生成路线" : "重新生成", loading: submitting) {
                Task { await generate() }
            }
            .padding(TripTheme.Space.medium)
            .background(TripTheme.Palette.surface)
        }
    }

    private func planCard(_ option: RouteComparisonReport.Option, index: Int) -> some View {
        AppCard {
            VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
                HStack {
                    AppText(option.strategy.title, role: .card)
                    Spacer()
                    AppTag(text: option.mode.title)
                }
                AppText(option.orderedStops.joined(separator: " → "))
                HStack(alignment: .top) {
                    AppText(option.inTransitSeconds.map(routeDuration) ?? "耗时待核实", role: .caption)
                    Spacer()
                    AppText(option.transportBudget?.total?.yuan ?? "交通费用待核实", role: .caption,
                            color: TripTheme.Palette.action)
                }
                HStack {
                    AppButton(title: selection == index ? "当前高亮" : "高亮路线", variant: .secondary) { selection = index }
                        .accessibilityAddTraits(selection == index ? .isSelected : [])
                    NavigationLink("路线详情") { BaselineResultView(jobID: option.sourceJobId, session: session) }
                        .buttonStyle(AppActionStyle())
                }
            }
        }
    }

    @ViewBuilder private func jobLinks(_ batch: BaselineBatch) -> some View {
        if let driving = batch.driving, driving.state != .succeeded {
            jobLink(.driving, job: driving)
        }
        if let rail = batch.rail, rail.state != .succeeded {
            jobLink(.rail, job: rail)
        }
    }

    private func jobLink(_ kind: PlanningJobKind, job: PlanningJob) -> some View {
        NavigationLink {
            PlanningProgressView(intentID: intent.id, session: session, kind: kind)
        } label: {
            Label(kind.title, systemImage: job.state.terminal ? "info.circle" : "clock")
        }
        .buttonStyle(AppActionStyle(variant: .quiet))
    }

    private func generate() async {
        guard !submitting else { return }
        submitting = true
        defer { submitting = false }
        let key = requestKey
        if let result = await session.authorized({ api, token in
            try await api.submitBaselineBatch(intentID: intent.id, key: key, using: token)
        }) {
            batch = result
            requestKey = UUID()
            revision = UUID()
        }
    }

    private func monitor() async {
        stalled = false
        var lastJobs: [String] = []
        for _ in 0..<90 {
            guard !Task.isCancelled else { return }
            guard let result = await session.authorized({ api, token in
                try await api.baselineBatch(intentID: intent.id, using: token)
            }) else {
                if !Task.isCancelled { stalled = true }
                return
            }
            batch = result
            if generateOnOpen && result.jobs.isEmpty && !startedAutomatically {
                startedAutomatically = true
                await generate()
                return
            }
            let finished = result.jobs.filter { $0.state == .succeeded || $0.state == .partial }
                .map { $0.id + ":" + String($0.lastSeq) }
            if !finished.isEmpty && finished != lastJobs {
                let query = PlanComparisonQuery(groupBudgetCny: nil, strictBudget: false, includeExplanation: nil)
                if let comparison = await session.authorized({ api, token in
                    try await api.comparePlans(intentID: intent.id, query: query, using: token)
                }) {
                    report = comparison
                    selection = min(selection, max(0, comparison.options.count - 1))
                    lastJobs = finished
                } else if !result.hasRunningJobs {
                    stalled = !Task.isCancelled
                }
            }
            if !result.hasRunningJobs { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
        stalled = !Task.isCancelled
    }
}

func routeDuration(_ seconds: Int) -> String {
    let minutes = (seconds + 59) / 60
    return minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分钟" : "\(minutes) 分钟"
}
