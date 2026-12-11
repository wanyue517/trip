import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct PhotoProbeView: View {
    @State private var selection: PhotosPickerItem?
    @State private var state: LoadState = .empty

    var body: some View {
        Form {
            Section {
                PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                    Label("选择照片", systemImage: "photo")
                }
            }
            Section("原始照片信息") {
                switch state {
                case .empty:
                    Text("选择一张照片查看拍摄时间和位置。")
                case .loading:
                    ProgressView("正在读取照片")
                case .loaded(let metadata):
                    LabeledContent("格式", value: metadata.format)
                    LabeledContent("拍摄时间", value: metadata.captureTime ?? "未知")
                    LabeledContent("拍摄时区", value: metadata.captureOffset ?? "未知")
                    LabeledContent("纬度", value: coordinateText(metadata.latitude))
                    LabeledContent("经度", value: coordinateText(metadata.longitude))
                case .failed:
                    Text("无法读取这张照片，可以重新选择。")
                }
            }
        }
        .navigationTitle("照片元数据")
        .task(id: selection) { await inspect(selection) }
    }

    private func inspect(_ item: PhotosPickerItem?) async {
        guard let item else {
            state = .empty
            return
        }
        state = .loading
        do {
            let data = try await item.loadTransferable(type: Data.self)
            try Task.checkCancellation()
            if let data, let metadata = PhotoMetadata(data: data) {
                state = .loaded(metadata)
            } else {
                state = .failed
            }
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }

    private func coordinateText(_ coordinate: Double?) -> String {
        coordinate.map { $0.formatted(.number.precision(.fractionLength(5))) } ?? "未知"
    }

    private enum LoadState {
        case empty, loading, loaded(PhotoMetadata), failed
    }
}

private struct PhotoMetadata {
    let format: String
    let captureTime: String?
    let captureOffset: String?
    let latitude: Double?
    let longitude: Double?

    init?(data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source) as String? else { return nil }

        let type = UTType(identifier)
        format = type?.preferredFilenameExtension?.uppercased() ?? identifier
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        let exif = properties?[kCGImagePropertyExifDictionary as String] as? [String: Any]
        captureTime = (exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
        captureOffset = captureTime == nil ? nil : exif?[kCGImagePropertyExifOffsetTimeOriginal as String] as? String

        let gps = properties?[kCGImagePropertyGPSDictionary as String] as? [String: Any]
        latitude = Self.coordinate(
            gps, valueKey: kCGImagePropertyGPSLatitude, referenceKey: kCGImagePropertyGPSLatitudeRef,
            positive: "N", negative: "S", limit: 90
        )
        longitude = Self.coordinate(
            gps, valueKey: kCGImagePropertyGPSLongitude, referenceKey: kCGImagePropertyGPSLongitudeRef,
            positive: "E", negative: "W", limit: 180
        )
    }

    private static func coordinate(
        _ gps: [String: Any]?, valueKey: CFString, referenceKey: CFString,
        positive: String, negative: String, limit: Double
    ) -> Double? {
        guard let magnitude = (gps?[valueKey as String] as? NSNumber)?.doubleValue,
              magnitude.isFinite, abs(magnitude) <= limit,
              let reference = gps?[referenceKey as String] as? String else { return nil }
        switch reference.uppercased() {
        case positive: return abs(magnitude)
        case negative: return -abs(magnitude)
        default: return nil
        }
    }
}
