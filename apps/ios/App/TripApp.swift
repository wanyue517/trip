import SwiftData
import SwiftUI

@main
struct TripApp: App {
    private let localStore = try? TripLocalStore.open()

    var body: some Scene {
        WindowGroup {
            Group {
                if let localStore {
                    TripShell(localStore: localStore).modelContainer(localStore)
                } else {
                    TripShell(localStore: nil)
                        .safeAreaInset(edge: .top) {
                            Text("本地存储暂时不可用，请重新打开应用。")
                                .font(.footnote)
                                .padding(8)
                                .frame(maxWidth: .infinity)
                                .background(.thinMaterial)
                        }
                }
            }
            .preferredColorScheme(.light)
        }
    }
}

struct RouteProbeView: View {
    var body: some View {
        AppScaffold {
            AppCard {
                VStack(spacing: TripTheme.Space.small) {
                    NavigationLink("录音与转写") { SpeechInputView() }
                        .buttonStyle(AppActionStyle(variant: .secondary))
                    NavigationLink("照片元数据") { PhotoProbeView() }
                        .buttonStyle(AppActionStyle(variant: .secondary))
                    NavigationLink("高德地图验证") { MapProbeView() }
                        .buttonStyle(AppActionStyle(variant: .secondary))
                    NavigationLink("接口验证") { FoundationProbeView() }
                        .buttonStyle(AppActionStyle(variant: .secondary))
                }
            }
            SampleRouteCard()
        }
        .toolbar(.visible, for: .navigationBar)
        .navigationTitle("验证工具")
        .navigationBarTitleDisplayMode(.inline)
    }
}
