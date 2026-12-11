import SwiftUI

struct MapProbeView: View {
    @State private var apiKey = ""
    @State private var policyAddress = ""
    @State private var showsConsent = false
    @State private var showsNodes = false
    @State private var map: UIView?
    @State private var error: String?

    var body: some View {
        VStack {
            if let map {
                MapSurface(map: map)
                Text("两点之间为示意连线")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("关闭地图") { self.map = nil }
            } else if MapProbeBridge.isSDKAvailable() {
                Form {
                    Section("高德测试配置") {
                        SecureField("高德 iOS Key", text: $apiKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("应用隐私政策网址", text: $policyAddress)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("查看隐私说明") {
                            showsConsent = true
                        }
                        .disabled(validPolicy == nil || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                        if let error { Text(error) }
                    }
                }
            } else {
                ContentUnavailableView("原生地图待启用", systemImage: "map",
                                       description: Text("当前可查看路线节点。"))
            }
            Spacer(minLength: 0)
            Button("查看路线节点") { showsNodes = true }
                .buttonStyle(.borderedProminent)
                .padding()
        }
        .navigationTitle("高德地图验证")
        .sheet(isPresented: $showsNodes) {
            NavigationStack {
                List {
                    Label("成都", systemImage: "1.circle")
                    Label("乐山", systemImage: "2.circle")
                }
                .navigationTitle("示例节点")
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsConsent) {
            NavigationStack {
                Form {
                    Section {
                        Text("本页通过北京高德图强科技有限公司的高德 iOS 地图 SDK 展示底图和示例节点。查看本页无需授予定位权限。")
                        if let validPolicy { Link("应用隐私政策", destination: validPolicy) }
                        Link("高德地图开放平台隐私权政策", destination: URL(string: "https://lbs.amap.com/home/privacy/")!)
                    }
                    Section {
                        Button("同意并查看地图") { openMap() }
                        Button("暂不启用", role: .cancel) { showsConsent = false }
                    }
                }
                .navigationTitle("地图隐私说明")
            }
        }
    }

    private var validPolicy: URL? {
        guard let url = URL(string: policyAddress.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host != nil else { return nil }
        return url
    }

    private func openMap() {
        map = MapProbeBridge.makeMap(apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        apiKey = ""
        showsConsent = false
        error = map == nil ? "地图暂时无法打开，可以查看路线节点。" : nil
    }

    private struct MapSurface: UIViewRepresentable {
        let map: UIView

        func makeUIView(context: Context) -> UIView { map }
        func updateUIView(_ uiView: UIView, context: Context) {}
    }
}
