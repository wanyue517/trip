import SwiftUI

struct ComponentCatalogView: View {
    @State private var destination = ""
    @State private var details = ""
    @State private var city: String?
    @State private var weekendOnly = false
    @State private var directRoute = false
    @State private var transport = "高铁"
    @State private var displayMode = "按目的地"
    @State private var date = Date.now
    @State private var showsDate = false
    @State private var showsDialog = false
    @State private var message: String?

    var body: some View {
        AppScaffold {
            AppSection(title: "按钮与状态") {
                AppButton(title: "保存偏好", icon: "checkmark") { message = "已保存示例偏好" }
                AppButton(title: "正在准备", variant: .secondary, loading: true) {}
                AppButton(title: "提交行程", variant: .secondary, disabled: true) {}
            }
            AppSection(title: "表单与选择") {
                AppInput(title: "目的地", placeholder: "输入目的地", value: $destination)
                AppTextArea(title: "行程要求", placeholder: "补充同行人或交通偏好", value: $details,
                            error: details.isEmpty ? "请补充一项行程要求。" : nil)
                AppSelect(title: "出发城市", options: ["成都", "重庆", "昆明"], value: $city)
                AppButton(title: "日期 " + date.formatted(date: .abbreviated, time: .omitted),
                          icon: "calendar", variant: .secondary) { showsDate = true }
                AppChoice(title: "优先直达路线", kind: .checkbox, selected: directRoute) { directRoute.toggle() }
                AppSwitch(title: "只看周末", isOn: $weekendOnly)
                ForEach(["高铁", "自驾"], id: \.self) { option in
                    AppChoice(title: option, kind: .radio, selected: transport == option) { transport = option }
                }
                AppSegmented(options: ["按目的地", "按出发日期"], title: { $0 }, selection: $displayMode)
            }
            AppSection(title: "卡片与反馈") {
                AppCard {
                    VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                        AppTag(text: "示例标签")
                        AppText("这一段较长的中文用来检查字体放大后的换行和布局。")
                    }
                }
                AppStateView(title: "没有保存的路线", icon: "map")
                AppStateView(title: "正在读取行程", icon: "arrow.clockwise", loading: true)
                AppStateView(title: "暂时无法连接", icon: "wifi.slash", detail: "稍后可以重新尝试。")
                AppButton(title: "清空示例", variant: .danger) { showsDialog = true }
            }
        }
        .navigationTitle("组件目录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(isPresented: $showsDate) {
            AppSheet(title: "出发日期") {
                DatePicker("出发日期", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
        }
        .modifier(AppDialog(title: "清空输入？", confirm: "清空", presented: $showsDialog) {
            destination = ""
            details = ""
            city = nil
            message = "已清空示例输入"
        })
        .overlay(alignment: .bottom) {
            if let message {
                AppToast(message: message)
                    .padding(TripTheme.Space.gutter)
                    .zIndex(TripTheme.Depth.overlay)
                    .allowsHitTesting(false)
            }
        }
        .task(id: message) {
            guard message != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            message = nil
        }
    }
}

private struct AppDialog: ViewModifier {
    let title: String
    let confirm: String
    @Binding var presented: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: $presented, titleVisibility: .visible) {
            Button(confirm, role: .destructive, action: action)
            Button("取消", role: .cancel) {}
        }
    }
}
