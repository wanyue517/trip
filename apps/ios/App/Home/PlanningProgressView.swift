import SwiftUI

struct LatestPlanningJob: Decodable, Sendable {
    let job: PlanningJob?
}

enum PlanningJobKind: String, Codable, Sendable {
    case prepare = "PREPARE", driving = "BASELINE_DRIVING", rail = "BASELINE_RAIL"

    var title: String {
        switch self {
        case .prepare: "规划输入检查"
        case .driving: "驾车基准路线"
        case .rail: "铁路基准路线"
        }
    }
}

struct PlanningJob: Decodable, Sendable {
    let id: String
    let intentId: String
    let state: State
    let stage: String
    let lastSeq: Int

    enum State: String, Decodable, Sendable {
        case queued = "QUEUED", running = "RUNNING", succeeded = "SUCCEEDED"
        case partial = "PARTIAL", failed = "FAILED", canceled = "CANCELED"

        var terminal: Bool { self != .queued && self != .running }
        var canRetry: Bool { self == .canceled || self == .failed || self == .partial }

        var label: String {
            switch self {
            case .queued: "等待检查"
            case .running: "正在检查旅行意图"
            case .succeeded: "规划输入已就绪"
            case .partial: "检查部分完成"
            case .failed: "检查未完成"
            case .canceled: "任务已取消"
            }
        }
    }
}

struct PlanningProgressView: View {
    let intentID: String
    let session: AccountSession
    var kind: PlanningJobKind = .prepare
    @Environment(\.scenePhase) private var scenePhase
    @State private var job: PlanningJob?
    @State private var loaded = false
    @State private var reconnectRequired = false
    @State private var monitoringRevision = UUID()

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else {
                if let job {
                    AppCard {
                        VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
                            if job.state.terminal {
                                AppTag(text: statusLabel(job.state), positive: job.state == .succeeded)
                            } else {
                                ProgressView(statusLabel(job.state))
                            }
                            if job.state == .succeeded && kind == .prepare {
                                AppText("旅行意图校验已通过，可以用于后续路线规划。", color: TripTheme.Palette.secondaryText)
                            }
                            if kind != .prepare && (job.state == .succeeded || job.state == .partial) {
                                NavigationLink("查看基准路线") {
                                    BaselineResultView(jobID: job.id, session: session)
                                }
                                .buttonStyle(AppActionStyle())
                                .disabled(session.isBusy)
                            }
                            if !job.state.terminal {
                                AppButton(title: "取消任务", variant: .danger, disabled: session.isBusy) {
                                    Task { await cancel(job.id) }
                                }
                            }
                            if job.state.canRetry {
                                AppButton(title: "重新提交", variant: .secondary, disabled: session.isBusy) { Task { await submit() } }
                            }
                        }
                    }
                } else if loaded {
                    if kind != .prepare {
                        AppText("查询会将出发地、必去地点和目的地发送给高德。", color: TripTheme.Palette.secondaryText)
                    }
                    AppButton(title: kind == .prepare ? "提交规划输入检查" : "查询并生成基准路线",
                              disabled: session.isBusy) { Task { await submit() } }
                } else if !reconnectRequired {
                    ProgressView("正在读取任务")
                }
                if reconnectRequired {
                    AppText("暂时无法更新进度。", color: TripTheme.Palette.danger)
                    AppButton(title: "重新连接", variant: .secondary, disabled: session.isBusy) {
                        monitoringRevision = UUID()
                    }
                }
                if let error = session.errorMessage {
                    AppText(error, color: TripTheme.Palette.danger)
                }
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task(id: MonitoringID(phase: scenePhase, revision: monitoringRevision)) {
            if scenePhase == .active { await monitor() }
        }
    }

    private func submit() async {
        let previous = job
        guard loaded, previous == nil || previous?.state.canRetry == true else { return }
        let base = kind.rawValue.lowercased() + ":" + intentID
        let key = previous.map { base + ":after:" + $0.id } ?? base
        if let created = await session.authorized({ api, token in
            try await api.submitPlanningJob(intentID: intentID, kind: kind, requestKey: key, using: token)
        }) {
            job = created
            monitoringRevision = UUID()
        }
    }

    private func cancel(_ id: String) async {
        if let stopped = await session.authorized({ api, token in
            try await api.cancelPlanningJob(id: id, using: token)
        }) {
            apply(stopped)
        }
    }

    private func monitor() async {
        reconnectRequired = false
        guard let latest = await session.authorized({ api, token in
            try await api.latestPlanningJob(intentID: intentID, kind: kind, using: token)
        }) else {
            if !Task.isCancelled { reconnectRequired = true }
            return
        }
        guard !Task.isCancelled else { return }
        if let current = latest.job {
            if job?.id == current.id { apply(current) } else { job = current }
        }
        loaded = true

        var consecutiveDisconnects = 0
        while !Task.isCancelled, let current = job, !current.state.terminal {
            await stream(current)
            if Task.isCancelled || job?.state.terminal == true { return }
            let cursorAdvanced = (job?.lastSeq ?? 0) > current.lastSeq
            consecutiveDisconnects = cursorAdvanced ? 0 : consecutiveDisconnects + 1
            do { try await Task.sleep(for: .seconds(min(8, max(1, consecutiveDisconnects * 2)))) }
            catch { return }
            if let updated = await session.authorized({ api, token in
                try await api.planningJob(id: current.id, using: token)
            }) {
                guard !Task.isCancelled else { return }
                apply(updated)
                if updated.lastSeq > current.lastSeq { consecutiveDisconnects = 0 }
            }
            if consecutiveDisconnects >= 4, job?.state.terminal != true {
                reconnectRequired = true
                return
            }
        }
    }

    private func stream(_ current: PlanningJob) async {
        guard let updates = await session.authorized({ api, token in
            try await api.planningEvents(jobID: current.id, after: current.lastSeq, using: token)
        }) else { return }
        do {
            for try await updated in updates {
                if Task.isCancelled { return }
                apply(updated)
                if updated.state.terminal { return }
            }
        } catch {
            // Recover the current state and resume from the last complete event.
        }
    }

    private func apply(_ update: PlanningJob) {
        guard let current = job, update.id == current.id, update.lastSeq >= current.lastSeq else { return }
        job = update
    }

    private func statusLabel(_ state: PlanningJob.State) -> String {
        guard kind != .prepare else { return state.label }
        switch state {
        case .queued: return "等待查询"
        case .running: return "正在查询路线分段"
        case .succeeded: return "基准路线已生成"
        case .partial: return "还有分段待核实"
        case .failed: return "路线生成失败"
        case .canceled: return state.label
        }
    }

    private struct MonitoringID: Equatable {
        let phase: ScenePhase
        let revision: UUID
    }
}
