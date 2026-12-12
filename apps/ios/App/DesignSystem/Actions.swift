import SwiftUI

enum AppButtonVariant {
    case primary, secondary, quiet, danger, ai

    var foreground: Color {
        switch self {
        case .primary: .white
        case .secondary, .quiet: TripTheme.Palette.action
        case .danger: TripTheme.Palette.danger
        case .ai: TripTheme.Palette.text
        }
    }

    var background: Color {
        switch self {
        case .primary: TripTheme.Palette.action
        case .secondary: TripTheme.Palette.softSurface
        case .quiet: .clear
        case .danger: TripTheme.Palette.dangerSurface
        case .ai: TripTheme.Palette.mint
        }
    }
}

struct AppActionStyle: ButtonStyle {
    var variant: AppButtonVariant = .primary
    var large = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, TripTheme.Space.standard)
            .padding(.vertical, TripTheme.Space.small)
            .frame(maxWidth: .infinity)
            .frame(minHeight: large ? TripTheme.Layout.largeButtonHeight : TripTheme.Layout.buttonHeight)
            .foregroundStyle(variant.foreground)
            .background {
                RoundedRectangle(cornerRadius: TripTheme.Radius.button)
                    .fill(variant.background)
                    .overlay {
                        if variant == .ai {
                            RoundedRectangle(cornerRadius: TripTheme.Radius.button)
                                .fill(TripTheme.Palette.aiGradient)
                        }
                    }
            }
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.56 : configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: TripTheme.Motion.press),
                       value: configuration.isPressed)
    }
}

struct AppButton: View {
    let title: String
    var icon: String?
    var variant: AppButtonVariant = .primary
    var large = false
    var loading = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: TripTheme.Space.small) {
                if loading {
                    ProgressView().tint(variant.foreground).accessibilityHidden(true)
                } else if let icon {
                    Image(systemName: icon).accessibilityHidden(true)
                }
                Text(title)
            }
        }
        .buttonStyle(AppActionStyle(variant: variant, large: large))
        .disabled(disabled || loading)
    }
}

struct PlannerIconButton: View {
    let title: String
    let icon: String
    var prominent = false
    var loading = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Group {
                if loading {
                    ProgressView().tint(TripTheme.Palette.surface)
                } else {
                    Image(systemName: icon).font(.body.weight(.semibold))
                }
            }
            .frame(width: TripTheme.Layout.hitTarget, height: TripTheme.Layout.hitTarget)
            .foregroundStyle(prominent ? TripTheme.Palette.surface : TripTheme.Palette.action)
            .background(prominent ? TripTheme.Palette.action : TripTheme.Palette.actionSurface, in: Circle())
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .disabled(loading)
    }
}

struct AIVoiceButton: View {
    enum Phase { case idle, listening, processing, ready, error }
    var phase: Phase = .idle
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 27, weight: .medium))
                .foregroundStyle(phase == .error ? TripTheme.Palette.danger : TripTheme.Palette.text)
                .frame(width: 72, height: 72)
                .background(TripTheme.Palette.aiGradient, in: Circle())
                .overlay { Circle().strokeBorder(TripTheme.Palette.surface.opacity(0.8), lineWidth: 1) }
                .background {
                    Circle().fill(TripTheme.Palette.aiGradient)
                        .scaleEffect(pulse ? 1.32 : 1.10)
                        .opacity(pulse ? 0.18 : 0.52)
                        .blur(radius: 6)
                }
                .frame(width: 96, height: 96)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .task(id: reduceMotion) {
            guard !reduceMotion else {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { pulse = false }
                return
            }
            withAnimation(.easeInOut(duration: TripTheme.Motion.breathe).repeatForever(autoreverses: true)) { pulse = true }
        }
    }

    private var icon: String {
        switch phase {
        case .idle: "mic"
        case .listening: "waveform"
        case .processing: "ellipsis"
        case .ready: "checkmark"
        case .error: "exclamationmark"
        }
    }

    private var label: String {
        switch phase {
        case .idle: "语音输入"
        case .listening: "正在录音"
        case .processing: "正在转写"
        case .ready: "转写完成"
        case .error: "重新录音"
        }
    }
}
