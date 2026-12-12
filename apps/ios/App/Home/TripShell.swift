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
                AppScaffold {
                    AppHeader(title: "行程")
                    SampleRouteCard()
                }
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
            }
            .tag(TripTab.trips)

            NavigationStack {
                AppScaffold {
                    AppHeader(title: "足迹")
                    AppCard {
                        VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
                            AppStateView(title: "还没有旅行足迹", icon: "mappin.and.ellipse",
                                         detail: "旅行中的到访地点会出现在这里。")
                            AppButton(title: "看看行程", variant: .secondary) { tab = .trips }
                        }
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
            }
            .tag(TripTab.footprints)

            NavigationStack {
                AppScaffold {
                    AppHeader(title: "我的")
                    AppCard {
                        VStack(spacing: TripTheme.Space.medium) {
                            NavigationLink(account.user == nil ? "账号与登录" : "账号资料") {
                                AccountView(session: account)
                            }
                            .buttonStyle(AppActionStyle())
                            NavigationLink("组件目录") { ComponentCatalogView() }
                                .buttonStyle(AppActionStyle(variant: .secondary))
                            NavigationLink("验证工具") { RouteProbeView() }
                                .buttonStyle(AppActionStyle(variant: .quiet))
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
            HomeView(ownerID: ownerID, localStore: localStore, session: session,
                     showFootprints: { tab = .footprints })
                .id(ownerID)
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) { AppTabBar(selection: $tab) }
        }
    }
}

private enum TripTab: String, CaseIterable, Identifiable {
    case home, trips, footprints, account
    var id: Self { self }

    var title: String {
        switch self {
        case .home: "首页"
        case .trips: "行程"
        case .footprints: "足迹"
        case .account: "我的"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .trips: "map"
        case .footprints: "point.bottomleft.forward.to.point.topright.scurvepath"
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
                    .background(selection == tab ? TripTheme.Palette.softSurface : .clear,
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
