import AVFoundation
import Combine
import SwiftUI
import UIKit

struct HoldToTalk: View {
    var large = false
    var statusChanged: ((String?) -> Void)? = nil
    let onTranscript: (String) -> Void
    @State private var input = SpeechInput(text: "")
    @State private var held = false
    @State private var handsFree = false
    @State private var willCancel = false
    @Environment(\.scenePhase) private var scene
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        VStack(spacing: TripTheme.Space.small) {
            Image(systemName: symbol)
                .font(large ? .system(size: 30, weight: .semibold) : .body.weight(.semibold))
                .foregroundStyle(willCancel ? TripTheme.Palette.danger : TripTheme.Palette.action)
                .frame(width: large ? 72 : 44, height: large ? 72 : 44)
                .background(large ? AnyShapeStyle(TripTheme.Palette.aiGradient) : AnyShapeStyle(TripTheme.Palette.actionSurface),
                            in: Circle())
                .overlay {
                    VoicePressRecognizer(onBegin: begin, onMove: move, onRelease: release, onCancel: cancelPress)
                        .accessibilityHidden(true)
                        .allowsHitTesting(enabled)
                }
                .accessibilityElement()
                .accessibilityLabel(input.phase == .recording ? "停止录音并发送" : "按住说话")
                .accessibilityIdentifier(large ? "home-hold-to-talk" : "chat-hold-to-talk")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("轻点两下开始或停止录音")
                .accessibilityAction { toggleAccessibleRecording() }
            if large {
                AppText(status ?? "按住说话，松开发送", role: .caption, color: statusColor)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .onChange(of: input.text) { _, text in
            guard !text.isEmpty else { return }
            input.text = ""
            onTranscript(text)
        }
        .onDisappear { cancelAll() }
        .onChange(of: scene) { _, scene in if scene == .background { cancelAll() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)) { note in
                if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                    input.interruptRecording()
                }
            }
        .accessibilityValue(status ?? "")
        .onChange(of: status, initial: true) { _, status in statusChanged?(status) }
        .onChange(of: input.phase) { _, phase in
            if phase == .idle { handsFree = false }
        }
    }

    private var symbol: String {
        switch input.phase {
        case .idle, .requesting: "mic"
        case .recording: willCancel ? "xmark" : "waveform"
        case .transcribing: "ellipsis"
        }
    }

    private var statusColor: Color { willCancel ? TripTheme.Palette.danger : TripTheme.Palette.secondaryText }

    private var status: String? {
        switch input.phase {
        case .idle: input.message
        case .requesting: "正在检查录音权限"
        case .recording: willCancel ? "松开取消" : handsFree ? "正在录音，再点一次停止" : "松开发送，上滑取消"
        case .transcribing: "正在转写"
        }
    }

    private func begin() {
        guard enabled, input.phase == .idle, !handsFree else { return }
        held = true
        willCancel = false
        Task {
            guard held else { return }
            await input.start { held }
        }
    }

    private func move(_ translation: CGFloat) {
        if held { willCancel = translation < -45 }
    }

    private func release(_ translation: CGFloat) {
        guard held else { return }
        held = false
        willCancel = false
        if translation < -45 { input.cancel() } else { input.releaseToTranscribe() }
    }

    private func cancelPress() {
        guard held else { return }
        held = false
        willCancel = false
        if input.phase == .recording { input.cancel() }
    }

    private func cancelAll() {
        held = false
        handsFree = false
        willCancel = false
        input.cancel()
    }

    private func toggleAccessibleRecording() {
        guard enabled else { return }
        switch input.phase {
        case .idle:
            handsFree = true
            Task { await input.start { handsFree } }
        case .requesting:
            cancelAll()
        case .recording:
            handsFree = false
            input.releaseToTranscribe()
        case .transcribing:
            break
        }
    }
}

private struct VoicePressRecognizer: UIViewRepresentable {
    let onBegin: () -> Void
    let onMove: (CGFloat) -> Void
    let onRelease: (CGFloat) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let gesture = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        gesture.minimumPressDuration = 0.15
        gesture.allowableMovement = 22
        view.addGestureRecognizer(gesture)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.control = self }

    @MainActor final class Coordinator: NSObject {
        var control: VoicePressRecognizer
        private var startY: CGFloat = 0

        init(_ control: VoicePressRecognizer) { self.control = control }

        @objc func press(_ gesture: UILongPressGestureRecognizer) {
            let y = gesture.location(in: gesture.view).y
            switch gesture.state {
            case .began:
                startY = y
                control.onBegin()
            case .changed:
                control.onMove(y - startY)
            case .ended:
                control.onRelease(y - startY)
            case .cancelled, .failed:
                control.onCancel()
            default:
                break
            }
        }
    }
}
