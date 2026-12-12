import SwiftUI

struct AccountView: View {
    let session: AccountSession
    @State private var mode: Mode = .login
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var invitation = ""

    var body: some View {
        AppScaffold(keyboardDismissMode: .immediately) {
            if let user = session.user {
                profileCard(user)
            } else {
                loginHeader
                form
                Label("默认私密", systemImage: "lock")
                    .font(.subheadline)
                    .foregroundStyle(TripTheme.Palette.secondaryText)
                    .frame(maxWidth: .infinity)
            }
            if let message = session.errorMessage {
                AppText(message, color: TripTheme.Palette.danger)
                    .accessibilityIdentifier("account-error")
                if session.user == nil && !session.serviceAddress.isEmpty {
                    AppButton(title: "重试恢复登录", variant: .quiet, disabled: session.isBusy) {
                        Task { await session.restore() }
                    }
                }
            }
        }
        .navigationTitle("旅行账号")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            if address.isEmpty { address = session.serviceAddress }
        }
        #if DEBUG
        .onChange(of: mode) { _, selection in
            if selection == .register, AccountFixture.id != nil {
                password = AccountFixture.password
            }
        }
        #endif
        .onDisappear {
            password = ""
            invitation = ""
        }
    }

    private var loginHeader: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
            HStack {
                Label("轻旅 AI", systemImage: "location.north.circle.fill")
                    .font(.headline)
                    .foregroundStyle(TripTheme.Palette.action)
                Spacer(minLength: TripTheme.Space.small)
                AppTag(text: "受邀体验版")
            }
            AppText("欢迎开启下一段轻盈旅程", role: .headline)
                .accessibilityAddTraits(.isHeader)
            AppText("使用已有账号或收到的邀请码进入。", color: TripTheme.Palette.secondaryText)
        }
        .padding(TripTheme.Space.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TripTheme.Palette.heroWash, in: RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
    }

    private var form: some View {
        AppCard(padding: TripTheme.Space.gutter) {
            VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
                AppSegmented(options: Mode.allCases, title: { $0.rawValue }, selection: $mode)
                if mode == .register {
                    AppInput(title: "邀请码", placeholder: "输入收到的六位邀请码", value: $invitation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                AppInput(title: "账号名称", placeholder: "输入账号名称", value: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                AppSecretInput(title: "访问密码", placeholder: "输入密码", value: $password,
                               contentType: mode == .register ? .newPassword : .password)
                AppButton(title: mode == .register ? "激活并进入轻旅" : "登录进入轻旅", loading: session.isBusy,
                          disabled: !canSubmit, action: submit)
                AppDisclosure(title: "服务设置") {
                    AppInput(title: "服务地址", placeholder: ServiceEndpoint.defaultAddress, value: $address, keyboard: .URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                   ServiceEndpoint.isDefaultHTTP(url) {
                    AppText("当前是 HTTP 测试服务，请使用测试账号。", role: .caption, color: TripTheme.Palette.secondaryText)
                }
            }
        }
        .disabled(session.isBusy)
    }

    private func profileCard(_ user: AccountProfile) -> some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
            VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 38))
                    .foregroundStyle(TripTheme.Palette.action)
                    .accessibilityHidden(true)
                AppText(user.displayName, role: .section)
                    .accessibilityIdentifier("account-profile-name")
                AppText(user.username, color: TripTheme.Palette.secondaryText)
            }
            .padding(TripTheme.Space.gutter)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TripTheme.Palette.heroWash, in: RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
            AppCard {
                NavigationLink("旅行偏好") { TravelPreferencesView(session: session) }
                    .buttonStyle(AppActionStyle(variant: .secondary))
                    .disabled(session.isBusy)
            }
            AppButton(title: "退出登录", variant: .danger, loading: session.isBusy) {
                Task { await session.logout() }
            }
        }
    }

    private var canSubmit: Bool {
        !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
            && (mode == .login || !invitation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func submit() {
        let submittedAddress = address
        let submittedUsername = username
        let submittedPassword = password
        let submittedInvite = mode == .register ? invitation.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        password = ""
        Task {
            await session.signIn(address: submittedAddress, username: submittedUsername,
                                 password: submittedPassword, invitation: submittedInvite)
            if session.user != nil {
                invitation = ""
                mode = .login
            }
        }
    }

    private enum Mode: String, CaseIterable {
        case login = "账号登录"
        case register = "邀请码激活"
    }
}
