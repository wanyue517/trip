import SwiftUI

@main
struct TripApp: App {
    var body: some Scene {
        WindowGroup { RouteProbeView() }
    }
}

private struct RouteProbeView: View {
    @State private var showsRoute = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("成都 → 乐山").font(.title2.bold())
                    Button("查看示例节点") { showsRoute = true }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    NavigationLink("录音与转写") {
                        SpeechProbeView()
                    }
                    NavigationLink("照片元数据") {
                        PhotoProbeView()
                    }
                    NavigationLink("高德地图验证") {
                        MapProbeView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .navigationTitle("路线验证")
            .sheet(isPresented: $showsRoute) {
                NavigationStack {
                    List {
                        Label("成都", systemImage: "1.circle")
                        Label("乐山", systemImage: "2.circle")
                    }
                    .navigationTitle("示例路线")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("关闭") { showsRoute = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }
}
