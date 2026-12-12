import SwiftUI
import WebKit

struct TripRouteMapPreview: View {
    let jobID: String
    let stopNames: [String]
    let session: AccountSession
    @State private var route: BaselinePlans.Route?

    var body: some View {
        Group {
            if let route {
                TripRouteMap(route: route)
            } else {
                RouteSchematic(title: "路线节点", stops: stopNames)
            }
        }
        .task {
            let plans = await session.authorized { api, token in try await api.baselinePlans(jobID: jobID, using: token) }
            if !Task.isCancelled { route = plans?.list.first?.route }
        }
    }
}

struct TripRouteMap: View {
    let route: BaselinePlans.Route
    @AppStorage("trip.amap.route-map.consent.v1") private var consent = false
    @State private var asksConsent = false
    @State private var showsWebMap = false
    @State private var webError = false
    @State private var nativeUnavailable = false
    @State private var selectedStop: Int?

    private typealias Coordinate = TravelReferenceReport.Coordinate
    private struct Marker {
        let index: Int
        let name: String
        let point: Coordinate

        var uriValue: String {
            let cleanName = name.replacingOccurrences(of: ",", with: "，")
                .replacingOccurrences(of: "|", with: "｜")
                .replacingOccurrences(of: ";", with: "；")
            return "\(point.longitude),\(point.latitude),\(cleanName)"
        }
    }

    private struct Line {
        let points: [Coordinate]
        let schematic: Bool
    }

    var body: some View {
        if markers.isEmpty {
            RouteSchematic(title: "路线节点", stops: route.stops.map(\.name))
        } else {
            AppCard {
                VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                    AppText("城际路线地图", role: .section)
                    if let settings, consent && !nativeUnavailable {
                        NativeRouteMap(apiKey: settings.key, markers: nativeMarkers, lines: nativeLines,
                                       selectedStop: selectedStop, failed: {
                                           nativeUnavailable = true
                                           showsWebMap = true
                                       })
                            .frame(height: 260)
                            .clipShape(.rect(cornerRadius: TripTheme.Radius.field))
                        if lines.contains(where: \.schematic) {
                            AppText("灰线为站点示意", role: .caption, color: TripTheme.Palette.secondaryText)
                        }
                        markerPicker
                    } else if let webURL {
                        if showsWebMap && !webError {
                            RouteWebMap(url: webURL, failed: { webError = true })
                                .frame(height: 260)
                                .clipShape(.rect(cornerRadius: TripTheme.Radius.field))
                            AppText(webMapDescription, role: .caption, color: TripTheme.Palette.secondaryText)
                        } else {
                            RouteStopTimeline(stops: route.stops.map(\.name))
                            if webError {
                                AppText("地图暂时无法加载", role: .caption, color: TripTheme.Palette.secondaryText)
                                Link("在高德地图中打开", destination: webURL)
                            } else {
                                AppButton(title: "打开高德地图", variant: .secondary) {
                                    if settings != nil && !nativeUnavailable { asksConsent = true } else { showsWebMap = true }
                                }
                            }
                        }
                    }
                    let missing = route.stops.count - markers.count
                    if missing > 0 {
                        AppText("\(missing) 个地点的地图位置待核实", role: .caption, color: TripTheme.Palette.secondaryText)
                    }
                }
            }
            .sheet(isPresented: $asksConsent) {
                NavigationStack {
                    Form {
                        Text("使用高德地图 SDK 展示旅行路线和底图。查看路线无需开启设备定位。")
                        if let settings { Link("应用隐私政策", destination: settings.policy) }
                        if let privacy = URL(string: "https://lbs.amap.com/home/privacy/") {
                            Link("高德隐私权政策", destination: privacy)
                        }
                        Button("同意并查看") {
                            consent = true
                            asksConsent = false
                        }
                        Button("仅查看网页版") {
                            showsWebMap = true
                            asksConsent = false
                        }
                    }
                    .navigationTitle("高德地图隐私说明")
                }
            }
        }
    }

    private var markers: [Marker] {
        route.stops.enumerated().compactMap { index, stop in
            guard !stop.excluded, let coordinate = stop.place?.coordinate, coordinate.isGaode else { return nil }
            return Marker(index: index, name: stop.name, point: coordinate)
        }
    }

    private var lines: [Line] {
        let points = Dictionary(uniqueKeysWithValues: markers.map { ($0.index, $0.point) })
        return route.legs.compactMap { leg in
            guard let from = points[leg.from], let to = points[leg.to], leg.status != .sameLocation else { return nil }
            if let shape = leg.reference?.shape, shape.count >= 2, shape.allSatisfy(\.isGaode) {
                return Line(points: shape, schematic: false)
            }
            return Line(points: [from, to], schematic: true)
        }
    }

    private var nativeMarkers: [[String: Any]] {
        markers.map { ["index": $0.index, "name": $0.name, "latitude": $0.point.latitude, "longitude": $0.point.longitude] }
    }

    private var nativeLines: [[String: Any]] {
        lines.map { line in
            ["points": line.points.map { [$0.latitude, $0.longitude] }, "schematic": line.schematic]
        }
    }

    private var markerPicker: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(markers, id: \.index) { marker in
                    Button(marker.name) { selectedStop = marker.index }
                        .buttonStyle(.bordered)
                        .accessibilityAddTraits(selectedStop == marker.index ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var showsDrivingWebRoute: Bool {
        route.mode == .driving && markers.count >= 2 && markers.count == route.stops.count
    }

    private var webMapDescription: String {
        if showsDrivingWebRoute { return "高德网页重新算路，费用以本页的方案参考为准。" }
        return markers.count > 10 ? "地图标出前九站与终点。" : "地图标出已核实的站点。"
    }

    private var webURL: URL? {
        let markers = markers
        var url = URLComponents()
        url.scheme = "https"
        if showsDrivingWebRoute, let from = markers.first, let to = markers.last {
            url.host = "www.amap.com"
            url.path = "/ssr/embed/dir"
            url.queryItems = [
                .init(name: "from", value: from.uriValue), .init(name: "to", value: to.uriValue),
                .init(name: "type", value: "car"), .init(name: "platform", value: "pc")
            ]
            if markers.count > 2 {
                url.queryItems?.append(.init(name: "via", value: markers.dropFirst().dropLast().map(\.uriValue).joined(separator: ";")))
            }
        } else if let last = markers.last {
            let display = markers.count > 10 ? Array(markers.prefix(9)) + [last] : markers
            url.host = "uri.amap.com"
            url.path = "/marker"
            url.queryItems = [.init(name: "markers", value: display.map(\.uriValue).joined(separator: "|")),
                              .init(name: "callnative", value: "0")]
        }
        return url.url
    }

    private var settings: (key: String, policy: URL)? {
        guard MapProbeBridge.isSDKAvailable(),
              let key = Bundle.main.object(forInfoDictionaryKey: "TripAmapIOSKey") as? String,
              key.range(of: #"^[A-Za-z0-9]{16,128}$"#, options: .regularExpression) != nil,
              let address = Bundle.main.object(forInfoDictionaryKey: "TripPrivacyPolicyURL") as? String,
              let policy = URL(string: address), policy.scheme == "https", policy.host != nil else { return nil }
        return (key, policy)
    }
}

private struct NativeRouteMap: UIViewRepresentable {
    let apiKey: String
    let markers: [[String: Any]]
    let lines: [[String: Any]]
    let selectedStop: Int?
    let failed: @MainActor () -> Void

    func makeUIView(context: Context) -> UIView {
        let reportFailure: () -> Void = { [failed] in
            Task { @MainActor in failed() }
        }
        if let map = MapProbeBridge.makeRouteMap(apiKey: apiKey, stops: markers, lines: lines,
                                               onFailure: reportFailure) { return map }
        reportFailure()
        return UIView()
    }

    func updateUIView(_ view: UIView, context: Context) {
        if let selectedStop { MapProbeBridge.selectStop(selectedStop, on: view) }
    }
}

private struct RouteWebMap: UIViewRepresentable {
    let url: URL
    let failed: @MainActor () -> Void

    func makeCoordinator() -> Delegate { Delegate(failed: failed) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    @MainActor
    final class Delegate: NSObject, WKNavigationDelegate {
        let failed: @MainActor () -> Void

        init(failed: @escaping @MainActor () -> Void) { self.failed = failed }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed() }
        }
    }
}
