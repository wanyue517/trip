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
            Image(systemName: "location.north.circle.fill")
                .font(.system(size: 36))
                .foregroundStyle(TripTheme.Palette.action)
                .accessibilityHidden(true)
            AppText("轻旅 AI", role: .headline)
                .accessibilityAddTraits(.isHeader)
            AppText("登录后继续你的旅行规划", color: TripTheme.Palette.secondaryText)
        }
        .padding(TripTheme.Space.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TripTheme.Palette.heroWash, in: RoundedRectangle(cornerRadius: TripTheme.Radius.hero))
    }

    private var form: some View {
        AppCard(padding: TripTheme.Space.gutter) {
            VStack(alignment: .leading, spacing: TripTheme.Space.standard) {
                AppSegmented(options: Mode.allCases, title: { $0.rawValue }, selection: $mode)
                AppDisclosure(title: "服务设置") {
                    AppInput(title: "服务地址", placeholder: ServiceEndpoint.defaultAddress, value: $address, keyboard: .URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                   ServiceEndpoint.isDefaultHTTP(url) {
                    AppText("此测试地址使用 HTTP，登录信息未加密。请使用测试账号。", role: .caption,
                            color: TripTheme.Palette.secondaryText)
                }
                AppInput(title: "账号名", placeholder: "输入账号名", value: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                AppSecretInput(title: "密码", placeholder: "输入密码", value: $password,
                               contentType: mode == .register ? .newPassword : .password)
                if mode == .register {
                    AppInput(title: "邀请码", placeholder: "输入收到的邀请码", value: $invitation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                AppButton(title: mode == .register ? "注册并登录" : "登录账号", loading: session.isBusy,
                          disabled: !canSubmit, action: submit)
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
        case login = "登录"
        case register = "受邀注册"
    }
}
