import SwiftUI

struct SavedTrip: Decodable, Sendable, Identifiable {
    let summary: Summary
    let snapshot: Snapshot?

    var id: String { summary.id }

    struct Summary: Decodable, Sendable, Identifiable {
        let id: String
        let title: String
        let state: String
        let startDate: String?
        let endDate: String?

        var dates: String? {
            switch (startDate, endDate) {
            case let (start?, end?) where start != end: "\(start) 至 \(end)"
            case let (start?, _): start
            case let (_, end?): "截至 \(end)"
            default: nil
            }
        }
    }

    struct Snapshot: Decodable, Sendable {
        let intent: TravelIntentDetails
        let route: BaselinePlans.Route
    }

    struct Page: Decodable, Sendable {
        let list: [Summary]
        let nextCursor: String?
    }
}

struct SaveTripButton: View {
    let jobID: String
    let session: AccountSession
    @State private var result: SavedTrip?
    @State private var showingTrip = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.xs) {
            AppButton(title: buttonTitle, disabled: saving || session.user == nil) {
                if result != nil {
                    showingTrip = true
                    return
                }
                saving = true
                error = nil
                Task {
                    defer { saving = false }
                    if let saved = await session.authorized({ api, token in
                        try await api.saveTrip(sourceJobID: jobID, using: token)
                    }) {
                        result = saved
                        showingTrip = true
                    } else {
                        error = session.errorMessage ?? "保存失败，请重试。"
                    }
                }
            }
            if let error {
                AppText(error, role: .caption, color: TripTheme.Palette.danger)
            }
        }
        .sheet(isPresented: $showingTrip) {
            if let trip = result {
                NavigationStack { SavedTripDetailView(summary: trip.summary, initial: trip, session: session, presented: true) }
            }
        }
    }

    private var buttonTitle: String {
        if saving { return "正在保存…" }
        return result == nil ? "保存为行程" : "查看已保存行程"
    }
}

struct SavedTripsView: View {
    let session: AccountSession
    let active: Bool
    @State private var trips: [SavedTrip.Summary] = []
    @State private var cursor: String?
    @State private var loaded = false
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        AppScaffold {
            AppHeader(title: "我的行程")
            if !trips.isEmpty {
                ForEach(trips) { trip in
                    NavigationLink {
                        SavedTripDetailView(summary: trip, session: session)
                    } label: {
                        AppCard {
                            HStack {
                                VStack(alignment: .leading, spacing: TripTheme.Space.xs) {
                                    AppText(trip.title, role: .card)
                                    AppText(trip.dates ?? "日期待定", role: .caption, color: TripTheme.Palette.secondaryText)
                                }
                                Spacer()
                                if trip.state == "DRAFT" { AppTag(text: "草稿") }
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
                if let cursor {
                    AppButton(title: "查看更多行程", variant: .secondary, disabled: loading) {
                        Task { await load(after: cursor) }
                    }
                }
            } else if loaded && error == nil {
                AppStateView(title: "还没有保存的行程", icon: "suitcase.rolling",
                             detail: "在聊天里选一条喜欢的路线，保存后就能在这里找到。")
            } else if error == nil {
                ProgressView("正在读取行程")
            }
            if let error {
                AppText(error, role: .caption, color: TripTheme.Palette.danger)
                AppButton(title: "重新读取", variant: .secondary, disabled: loading) { Task { await load() } }
            }
            NavigationLink("规划会话") { TravelHistoryView(session: session) }
                .buttonStyle(AppActionStyle(variant: .secondary))
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: active) { if active { await load() } }
        .refreshable { await load() }
    }

    private func load(after cursor: String? = nil) async {
        guard !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        let page = await session.authorized { api, token in try await api.savedTrips(cursor: cursor, using: token) }
        guard !Task.isCancelled else { return }
        if let page {
            if cursor == nil { trips = page.list } else { trips.append(contentsOf: page.list) }
            self.cursor = page.nextCursor
            loaded = true
        } else {
            error = session.errorMessage ?? "暂时无法读取行程，请重试。"
        }
    }
}

struct SavedTripDetailView: View {
    let summary: SavedTrip.Summary
    var initial: SavedTrip? = nil
    let session: AccountSession
    var presented = false
    @State private var fetched: SavedTrip?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let trip = fetched ?? initial
        let current = trip?.summary ?? summary
        AppScaffold {
            AppHeader(title: current.title)
            AppCard {
                VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                    if current.state == "DRAFT" { AppTag(text: "行程草稿") }
                    AppText(current.dates ?? "日期待定")
                    if let days = trip?.snapshot?.intent.days { AppText("计划 \(days) 天", role: .caption) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let snapshot = trip?.snapshot {
                AppSection(title: "路线总览") {
                    RouteSchematic(title: snapshot.route.mode.title, stops: snapshot.route.stops.map(\.name))
                    AppCard {
                        BaselineRouteSummary(route: snapshot.route)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                AppSection(title: "分段详情") {
                    ForEach(snapshot.route.legs) { leg in
                        BaselineRouteSegment(leg: leg, stops: snapshot.route.stops)
                    }
                }
            } else if let error {
                AppText(error, color: TripTheme.Palette.danger)
                AppButton(title: "重新读取", variant: .secondary, disabled: session.isBusy) { Task { await load() } }
            } else if trip == nil {
                ProgressView("正在读取路线")
            } else {
                AppStateView(title: "还没有路线", icon: "map")
            }
        }
        .navigationTitle("行程详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if presented { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .task { if initial == nil && fetched == nil { await load() } }
    }

    private func load() async {
        error = nil
        fetched = await session.authorized { api, token in try await api.savedTrip(id: summary.id, using: token) }
        if fetched == nil { error = session.errorMessage ?? "暂时无法读取路线，请重试。" }
    }
}
