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
                        TravelHistoryView(session: account)
                            .id(draftOwner)
                    } else {
                        AppScaffold {
                            AppHeader(title: "规划")
                            AppStateView(title: "登录后查看旅行会话", icon: "person.crop.circle")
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
                    AppCard {
                        VStack(spacing: TripTheme.Space.medium) {
                            NavigationLink(account.user == nil ? "账号与登录" : "账号资料") {
                                AccountView(session: account)
                            }
                            .buttonStyle(AppActionStyle(variant: account.user == nil ? .primary : .secondary))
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

    var body: some View {
        NavigationStack {
            HomeView(ownerID: ownerID, localStore: localStore, session: session)
                .id(ownerID)
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
        }
    }
}

private enum TripTab: String, CaseIterable, Identifiable {
    case home, planning, account
    var id: Self { self }

    var title: String {
        switch self {
        case .home: "首页"
        case .planning: "规划"
        case .account: "我的"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .planning: "map"
        case .account: "person.crop.circle"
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
                    .background(selection == tab ? TripTheme.Palette.actionSurface : .clear,
                                in: RoundedRectangle(cornerRadius: TripTheme.Radius.button))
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
