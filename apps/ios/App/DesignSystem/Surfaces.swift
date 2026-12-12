import SwiftUI

struct AppCard<Content: View>: View {
    var padding: CGFloat = TripTheme.Space.standard
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TripTheme.Palette.surface, in: RoundedRectangle(cornerRadius: TripTheme.Radius.card))
            .shadow(color: TripTheme.Depth.shadow, radius: TripTheme.Depth.radius, y: TripTheme.Depth.offset)
    }
}

struct AppSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.medium) {
            AppText(title, role: .section).accessibilityAddTraits(.isHeader)
            content
        }
    }
}

struct AppDisclosure<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        DisclosureGroup {
            content.padding(.top, TripTheme.Space.small)
        } label: {
            AppText(title, role: .card)
                .frame(maxWidth: .infinity, minHeight: TripTheme.Layout.hitTarget, alignment: .leading)
        }
        .tint(TripTheme.Palette.action)
    }
}

struct AppTag: View {
    let text: String
    var positive = false

    var body: some View {
        AppText(text, role: .caption, color: positive ? TripTheme.Palette.success : TripTheme.Palette.action)
            .padding(.horizontal, TripTheme.Space.medium)
            .padding(.vertical, TripTheme.Space.xs)
            .background(positive ? TripTheme.Palette.successSurface : TripTheme.Palette.softSurface, in: Capsule())
    }
}

struct AppSegmented<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(options, id: \.self) { option in
                Button { selection = option } label: {
                    AppText(title(option), color: selection == option ? TripTheme.Palette.action : TripTheme.Palette.secondaryText)
                        .padding(.horizontal, TripTheme.Space.small)
                        .frame(maxWidth: .infinity, minHeight: TripTheme.Layout.hitTarget)
                        .background(selection == option ? TripTheme.Palette.surface : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
        .padding(TripTheme.Space.xs)
        .background(TripTheme.Palette.softSurface, in: RoundedRectangle(cornerRadius: TripTheme.Radius.button))
    }
}

struct AppSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: TripTheme.Space.standard) { content }
                    .frame(maxWidth: TripTheme.Layout.maxContentWidth, alignment: .leading)
                    .padding(TripTheme.Space.gutter)
                    .frame(maxWidth: .infinity)
            }
            .background(TripTheme.Palette.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                        .frame(minHeight: TripTheme.Layout.hitTarget)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

struct AppStateView: View {
    let title: String
    let icon: String
    var detail: String?
    var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            if loading {
                ProgressView().tint(TripTheme.Palette.action).accessibilityHidden(true)
            } else {
                Image(systemName: icon).font(.title2).foregroundStyle(TripTheme.Palette.action).accessibilityHidden(true)
            }
            AppText(title, role: .card)
            if let detail { AppText(detail, color: TripTheme.Palette.secondaryText) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(TripTheme.Space.medium)
        .accessibilityElement(children: .combine)
    }
}

struct AppToast: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.body.weight(.semibold))
            .foregroundStyle(TripTheme.Palette.success)
            .padding(TripTheme.Space.medium)
            .background(TripTheme.Palette.successSurface, in: RoundedRectangle(cornerRadius: TripTheme.Radius.button))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

struct AppHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            AppText(title, role: .headline).accessibilityAddTraits(.isHeader)
            if let subtitle { AppText(subtitle, color: TripTheme.Palette.secondaryText) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AppScaffold<Content: View>: View {
    var keyboardDismissMode: ScrollDismissesKeyboardMode = .interactively
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TripTheme.Space.section) { content }
                .frame(maxWidth: TripTheme.Layout.maxContentWidth, alignment: .leading)
                .padding(.horizontal, TripTheme.Space.gutter)
                .padding(.vertical, TripTheme.Space.large)
                .frame(maxWidth: .infinity)
        }
        .background(TripTheme.Palette.background.ignoresSafeArea())
        .scrollDismissesKeyboard(keyboardDismissMode)
    }
}
