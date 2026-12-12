# iOS TestFlight 内测发布

`ios-ci` 验证无签名的 Release 归档、App 图标和模拟器。需要上传时，在 GitHub Actions 手动运行 `ios-testflight` 的 `main` 分支。工作流使用 Xcode 26.3 签名、归档和上传，导出的构建限 TestFlight 内部测试。

如需自行签名，从 `ios-ci` 的 Artifacts 下载 `TripApp-unsigned-ipa`，解压 GitHub 提供的 ZIP 后取得 `TripApp-unsigned.ipa`。这是普通的 arm64 iPhone Release 版本。使用自己的签名身份和匹配的描述文件签名后再安装。

## 1. 准备 Apple 账号和文件

1. 在 Apple Developer 的 Certificates, Identifiers & Profiles 中注册显式 App ID。在 App Store Connect 的 Apps 中建立 iOS App 记录，选择相同的 Bundle ID。
2. 创建 Apple Distribution 证书，准备含匹配私钥的带密码 `.p12`。为同一个 App ID 和证书创建 **App Store Connect** 类型的描述文件，下载 `.mobileprovision`。
3. 在 App Store Connect 的 Users and Access → Integrations → App Store Connect API 中创建团队 API Key，角色选 **App Manager**。记下 Key ID、Issuer ID，下载一次性提供的 `.p8`。

如果只有 Windows，且团队已有授权使用的 `.p12`，可用现有证书及对应描述文件。新建时可在仓库外的私有目录用 OpenSSL 生成 CSR，将 `.csr` 上传到 Apple Developer 创建 Apple Distribution 证书，下载得到 `.cer` 后再和原私钥打包。打包会提示设置导出密码。

```powershell
openssl req -new -newkey rsa:2048 -keyout ios-distribution.key -out ios-distribution.csr
openssl x509 -inform DER -in distribution.cer -out ios-distribution.pem
openssl pkcs12 -export -inkey ios-distribution.key -in ios-distribution.pem -out ios-distribution.p12 -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
```

[Apple 证书管理](https://developer.apple.com/account/resources/certificates/list) · [Apple 上传构建](https://developer.apple.com/help/app-store-connect/manage-builds/upload-builds/) · [GitHub macOS 签名说明](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications)

## 2. 配置 GitHub 的 testflight 环境

打开仓库 **Settings → Environments → New environment**，创建 `testflight`。在对应区域添加以下字段。签名文件只放在本地私有目录与 GitHub Secrets。

| 类型 | 名称 | 填入内容 |
|---|---|---|
| Variable | `IOS_BUNDLE_ID` | Apple App ID 与 App Store Connect App 记录使用的 Bundle ID |
| Variable | `APPLE_TEAM_ID` | Apple Developer Membership Details 中的 Team ID |
| Secret | `IOS_DISTRIBUTION_CERTIFICATE_BASE64` | `.p12` 文件的 Base64 |
| Secret | `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` | 导出 `.p12` 时设置的密码 |
| Secret | `IOS_PROVISIONING_PROFILE_BASE64` | `.mobileprovision` 文件的 Base64 |
| Secret | `ASC_API_KEY_BASE64` | `.p8` 文件的 Base64 |
| Secret | `ASC_API_KEY_ID` | App Store Connect 的 Key ID |
| Secret | `ASC_API_ISSUER_ID` | App Store Connect 的 Issuer ID |

在 Windows PowerShell 中运行下面这条命令，将文件的单行 Base64 放入剪贴板，直接粘贴到对应的 Secret。对三份文件分别执行，替换文件名。

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path './ios-distribution.p12'))) | Set-Clipboard
```

## 3. 上传和安装

在 [GitHub Actions](https://github.com/wanyue517/trip/actions/workflows/ios-testflight.yml) 中选择 **Run workflow → main → Run workflow**。上传完成后到 **App Store Connect → App → TestFlight**，等 Apple 处理构建，填写页面要求的测试或合规信息，再将构建添加到内部测试组。用组内受邀账号登录 iPhone 的 TestFlight 安装。 [Apple 内部测试说明](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)

要在路线详情和行程里启用原生高德地图，在 GitHub Actions 配置 `AMAP_IOS_KEY` Secret 和 `TRIP_PRIVACY_POLICY_URL` Variable。iOS Key 要匹配最终签名使用的 Bundle ID。隐私政策应为已发布的 HTTPS 页面并包含高德 SDK 信息。自行签名时下载 `TripApp-amap-unsigned-ipa`，使用 TestFlight 时勾选 `include_amap`。用户首次打开原生地图时会看到隐私说明。缺少原生地图配置时，页面可打开高德网页版。 [高德 iOS SDK 隐私说明](https://lbs.amap.com/api/ios-sdk/guide/create-project/note)

## 4. 按报错定位

| 日志内容 | 处理 |
|---|---|
| `Missing ... in the GitHub testflight environment` | 检查字段是否为正确的 Variable 或 Secret，以及环境是否叫 `testflight`。 |
| `PKCS#12`、`MAC verification failed` | 检查证书 Base64 与导出密码，确认 `.p12` 同时包含 Apple Distribution 证书和匹配私钥。 |
| `provisioning profile`、`No profiles` | 用相同的 Team ID、Bundle ID 和证书重新创建 App Store Connect 描述文件，替换对应 Secret。 |
| 上传报 `401`、`403` 或找不到 App | 核对团队 API Key 的角色、Key ID、Issuer ID，确认同一个团队中已有该 Bundle ID 对应的 iOS App 记录。 |
| 上传成功但 TestFlight 还未显示 | 到 App Store Connect 查看构建处理和合规状态。处理完成后才可添加到内部组。 |
