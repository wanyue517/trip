import SwiftUI
import SwiftData

struct TripShell: View {
    @State private var tab: TripTab = .home
    let localStore: ModelContainer?
    @State private var account = AccountSession.makeDefault()

    var body: some View {
        TabView(selection: $tab) {
            HomeTab(ownerID: draftOwner, localStore: localStore, session: account, tab: $tab)
                .tag(TripTab.home)

            NavigationStack {
                Group {
                    if account.user != nil {
                        SavedTripsView(session: account, active: tab == .planning)
                            .id(draftOwner)
                    } else {
                        AppScaffold {
                            AppHeader(title: "行程")
                            AppStateView(title: "登录后查看保存的行程", icon: "person.crop.circle")
                            NavigationLink("账号与登录") { AccountView(session: account) }
                                .buttonStyle(AppActionStyle())
                        }
                        .toolbar(.hidden, for: .navigationBar)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
            }
            .tag(TripTab.planning)

            NavigationStack {
                AppScaffold {
                    AppHeader(title: "足迹")
                    AppStateView(title: "足迹尚未开放", icon: "map")
                }
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
            }
            .tag(TripTab.footprints)

            NavigationStack {
                AppScaffold {
                    VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                        AppText("我的", role: .headline)
                            .accessibilityAddTraits(.isHeader)
                        if let user = account.user {
                            Label(user.displayName, systemImage: "person.crop.circle.fill")
                                .foregroundStyle(TripTheme.Palette.action)
                        }
                    }
                    .padding(TripTheme.Space.gutter)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TripTheme.Palette.heroWash, in: RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
                    if account.user != nil {
                        TravelPreferencesView(session: account, embedded: true)
                            .id(draftOwner)
                    }
                    AppCard {
                        VStack(spacing: TripTheme.Space.medium) {
                            NavigationLink(account.user == nil ? "账号与登录" : "账号资料") {
                                AccountView(session: account)
                            }
                            .buttonStyle(AppActionStyle(variant: account.user == nil ? .primary : .secondary))
                            if account.user != nil {
                                AppButton(title: "退出当前登录", variant: .quiet, disabled: account.isBusy) {
                                    Task { await account.logout() }
                                }
                            }
                            #if DEBUG
                            NavigationLink("组件目录") { ComponentCatalogView() }
                                .buttonStyle(AppActionStyle(variant: .secondary))
                            NavigationLink("验证工具") { RouteProbeView() }
                                .buttonStyle(AppActionStyle(variant: .quiet))
                            #endif
                        }
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
            }
            .tag(TripTab.account)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .tint(TripTheme.Palette.action)
        .task { await account.restore() }
    }

    private var draftOwner: String {
        account.user.map { "account:" + account.serviceAddress + "#" + $0.id } ?? "guest"
    }
}

private struct HomeTab: View {
    let ownerID: String
    let localStore: ModelContainer?
    let session: AccountSession
    @Binding var tab: TripTab
    @State private var incomingDraft: String?
    @State private var requiresAccount = false
    @State private var showsHistory = false

    var body: some View {
        NavigationStack {
            HomeView(ownerID: ownerID, localStore: localStore, session: session,
                     openHistory: {
                         if session.user == nil { requiresAccount = true } else { showsHistory = true }
                     },
                     signIn: { text in
                         incomingDraft = text.isEmpty ? nil : text
                         requiresAccount = true
                     }, incomingDraft: $incomingDraft)
                .id(ownerID)
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
                .navigationDestination(isPresented: $showsHistory) { TravelHistoryView(session: session) }
        }
        .sheet(isPresented: $requiresAccount) {
            NavigationStack { AccountView(session: session) }
        }
        .onChange(of: session.user?.id) { _, accountID in
            if accountID != nil { requiresAccount = false }
        }
    }
}

private enum TripTab: String, CaseIterable, Identifiable {
    case home, planning, footprints, account
    var id: Self { self }

    var title: String {
        switch self {
        case .home: "首页"
        case .planning: "行程"
        case .footprints: "足迹"
        case .account: "我的"
        }
    }

    var icon: String {
        switch self {
        case .home: "location.north.circle"
        case .planning: "suitcase.rolling"
        case .footprints: "map"
        case .account: "person"
        }
    }
}

private struct AppTabBar: View {
    @Binding var selection: TripTab

    var body: some View {
        HStack(spacing: TripTheme.Space.xs) {
            ForEach(TripTab.allCases) { tab in
                Button { selection = tab } label: {
                    VStack(spacing: TripTheme.Space.xs) {
                        Image(systemName: tab.icon).font(.body.weight(.medium))
                            .accessibilityHidden(true)
                        AppText(tab.title, role: .caption, color: tint(for: tab))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(tint(for: tab))
                    .padding(.vertical, TripTheme.Space.xs)
                    .frame(maxWidth: .infinity, minHeight: TripTheme.Layout.hitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, TripTheme.Space.medium)
        .padding(.vertical, TripTheme.Space.small)
        .background(TripTheme.Palette.surface)
        .overlay(alignment: .top) { Divider().accessibilityHidden(true) }
    }

    private func tint(for tab: TripTab) -> Color {
        selection == tab ? TripTheme.Palette.action : TripTheme.Palette.secondaryText
    }
}
