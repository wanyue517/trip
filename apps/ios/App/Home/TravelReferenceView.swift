import SwiftUI

struct TravelReferenceReport: Decodable, Sendable {
    let origin: Resolution
    let destination: Resolution
    let driving: Transport
    let rail: Transport

    struct Resolution: Decodable, Sendable {
        let query: String
        let status: Status
        let place: Place?
        let candidates: [Place]

        enum Status: String, Decodable, Sendable {
            case resolved = "RESOLVED", needsConfirmation = "NEEDS_CONFIRMATION", notFound = "NOT_FOUND"
            case unavailable = "PROVIDER_UNAVAILABLE", notConfigured = "PROVIDER_NOT_CONFIGURED"

            var label: String {
                switch self {
                case .resolved: "地点已匹配"
                case .needsConfirmation: "请在旅行意图里补充城市或完整地名"
                case .notFound: "暂无地点匹配，请核对地名"
                case .unavailable: "地点数据暂不可用"
                case .notConfigured: "地图服务尚未配置"
                }
            }
        }
    }

    struct Place: Decodable, Sendable {
        let name: String
        let city: String?
        let province: String?
        let district: String?
        let coordinate: Coordinate

        var region: String {
            [province, city, district].compactMap { $0 }.reduce(into: [String]()) { parts, next in
                if !parts.contains(next) { parts.append(next) }
            }.joined(separator: " · ")
        }
    }

    struct Coordinate: Decodable, Sendable {
        let longitude: Double
        let latitude: Double
        let crs: String

        var isGaode: Bool {
            crs == "GCJ-02" && (-180...180).contains(longitude) && (-90...90).contains(latitude)
                && (longitude != 0 || latitude != 0)
        }
    }

    struct Transport: Decodable, Sendable {
        let evidence: Evidence
        let reason: Reason?
        let sourceUrl: URL
        let checkedAt: String?
        let durationSeconds: Int?
        let distanceMeters: Int?
        let trainNumbers: [String]
        let tollCny: Decimal?
        let railFares: [RailFare]?
        let shape: [Coordinate]?

        enum Evidence: String, Decodable, Sendable { case reference = "VERIFIED_REFERENCE", unverified = "UNVERIFIED" }
        enum Reason: String, Decodable, Sendable {
            case notConfigured = "PROVIDER_NOT_CONFIGURED", unavailable = "PROVIDER_UNAVAILABLE"
            case unresolved = "PLACE_UNRESOLVED", noReference = "NO_PROVIDER_REFERENCE", cityRequired = "CITY_REQUIRED"
            case sameLocation = "SAME_LOCATION"

            var label: String {
                switch self {
                case .notConfigured: "地图服务尚未配置"
                case .unavailable: "供应商暂未返回可用数据"
                case .unresolved: "请先核对出发地和目的地"
                case .noReference: "本次未查到可用参考"
                case .cityRequired: "铁路参考需要明确的出发和到达城市"
                case .sameLocation: "两个地点匹配到同一坐标"
                }
            }
        }
    }

    struct RailFare: Decodable, Sendable {
        let trainNumber: String
        let seatCode: String
        let priceCny: Decimal

        var seatName: String {
            switch seatCode {
            case "0": "席别未分"
            case "9": "特等座"
            case "10": "硬座"
            case "11": "软座"
            case "12": "一等座"
            case "13": "二等座"
            case "14": "硬卧上铺"
            case "15": "硬卧中铺"
            case "16": "硬卧下铺"
            case "17": "软卧上铺"
            case "18": "软卧下铺"
            case "19": "高级软卧上铺"
            case "20": "高级软卧下铺"
            case "21": "商务座"
            default: "席别 \(seatCode)"
            }
        }
    }
}

struct TransportCostReference: View {
    let transport: TravelReferenceReport.Transport

    var body: some View {
        if let toll = transport.tollCny {
            AppText("过路费参考 \(toll.formatted(.currency(code: "CNY"))) / 车")
            AppText("油费与停车费另计", role: .caption, color: TripTheme.Palette.secondaryText)
        }
        if let fares = transport.railFares, !fares.isEmpty {
            ForEach(Array(fares.enumerated()), id: \.offset) { entry in
                let fare = entry.element
                AppText("\(fare.trainNumber) · \(fare.seatName) · \(fare.priceCny.formatted(.currency(code: "CNY")))")
            }
            let unpriced = transport.trainNumbers.filter { train in !fares.contains(where: { $0.trainNumber == train }) }
            if !unpriced.isEmpty {
                AppText("\(unpriced.joined(separator: "、")) 票价待核实", role: .caption, color: TripTheme.Palette.secondaryText)
            }
            AppText("每人参考价，实际票价和余票以购票时查询为准", role: .caption, color: TripTheme.Palette.secondaryText)
        }
    }
}

struct TravelReferenceView: View {
    let intentID: String
    let session: AccountSession
    @State private var report: TravelReferenceReport?

    var body: some View {
        AppScaffold {
            if session.user == nil {
                AppStateView(title: session.errorMessage ?? "请先登录旅行账号", icon: "person.crop.circle")
            } else {
                AppText("查询会把已确认的出发地和目的地发送给高德。结果仅供出行参考。", color: TripTheme.Palette.secondaryText)
                AppButton(title: report == nil ? "查询地点与交通" : "重新查询", loading: session.isBusy) {
                    Task { await query() }
                }
                if let error = session.errorMessage {
                    AppText(error, color: TripTheme.Palette.danger)
                }
                if let report {
                    location("出发地", report.origin)
                    location("目的地", report.destination)
                    transport("驾车", report.driving, durationLabel: "路线耗时")
                    transport("铁路", report.rail, durationLabel: "含铁路的公交方案耗时")
                }
            }
        }
        .navigationTitle("地点与交通参考")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func location(_ title: String, _ result: TravelReferenceReport.Resolution) -> some View {
        AppSection(title: title) {
            AppCard {
                VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                    AppText(result.query, role: .card)
                    AppText(result.status.label, color: TripTheme.Palette.secondaryText)
                    if let selected = result.place {
                        place(selected)
                        AppText(selected.coordinate.crs, role: .caption, color: TripTheme.Palette.secondaryText)
                    } else {
                        ForEach(Array(result.candidates.enumerated()), id: \.offset) { candidate in
                            place(candidate.element)
                        }
                    }
                }
                .textSelection(.enabled)
            }
        }
    }

    private func place(_ place: TravelReferenceReport.Place) -> some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.xs) {
            AppText(place.name)
            if !place.region.isEmpty {
                AppText(place.region, role: .caption, color: TripTheme.Palette.secondaryText)
            }
        }
    }

    private func transport(_ title: String, _ value: TravelReferenceReport.Transport, durationLabel: String) -> some View {
        AppSection(title: title) {
            AppCard {
                VStack(alignment: .leading, spacing: TripTheme.Space.small) {
                    if value.evidence == .reference {
                        AppTag(text: "高德参考", positive: true)
                        if let seconds = value.durationSeconds {
                            AppText("\(durationLabel)约 \((seconds + 59) / 60) 分钟")
                        }
                        if let meters = value.distanceMeters {
                            AppText("路线约 \((Double(meters) / 1_000).formatted(.number.precision(.fractionLength(1)))) 公里")
                        }
                        if !value.trainNumbers.isEmpty {
                            AppText("参考车次 \(value.trainNumbers.joined(separator: "、"))")
                        }
                        TransportCostReference(transport: value)
                        if value.tollCny == nil && value.railFares?.isEmpty != false {
                            AppText("费用待核实", role: .caption, color: TripTheme.Palette.secondaryText)
                        }
                    } else {
                        AppTag(text: "待核实")
                        if let reason = value.reason { AppText(reason.label, color: TripTheme.Palette.secondaryText) }
                    }
                    if let checkedAt = value.checkedAt,
                       let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(checkedAt))
                        ?? (try? Date.ISO8601FormatStyle().parse(checkedAt)) {
                        AppText("查询于 \(date.formatted(.dateTime.month().day().hour().minute()))",
                                role: .caption, color: TripTheme.Palette.secondaryText)
                    }
                    Link("高德接口说明", destination: value.sourceUrl)
                        .buttonStyle(AppActionStyle(variant: .quiet))
                }
            }
        }
    }

    private func query() async {
        if let result = await session.authorized({ api, token in
            try await api.travelReferences(intentID: intentID, using: token)
        }) {
            report = result
        }
    }
}
