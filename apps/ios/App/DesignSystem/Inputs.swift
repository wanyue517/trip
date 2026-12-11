import SwiftUI
import UIKit

struct AppInput: View {
    let title: String
    let placeholder: String
    @Binding var value: String
    var error: String?
    var keyboard: UIKeyboardType = .default
    var search = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            AppText(title, role: .caption)
            HStack(spacing: TripTheme.Space.small) {
                if search {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(TripTheme.Palette.secondaryText)
                        .accessibilityHidden(true)
                }
                TextField(placeholder, text: $value)
                    .font(.body)
                    .keyboardType(keyboard)
                    .accessibilityLabel(title)
                    .focused($focused)
                    .frame(minHeight: TripTheme.Layout.hitTarget)
                if !value.isEmpty {
                    Button { value = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: TripTheme.Layout.hitTarget, minHeight: TripTheme.Layout.hitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(TripTheme.Palette.secondaryText)
                    .accessibilityLabel("清除" + title)
                }
            }
            .padding(.leading, TripTheme.Space.standard)
            .padding(.trailing, TripTheme.Space.small)
            .frame(minHeight: TripTheme.Layout.fieldHeight)
            .modifier(AppFieldSurface(focused: focused, invalid: error != nil))
            if let error { AppText(error, role: .caption, color: TripTheme.Palette.danger) }
        }
    }
}

struct AppTextArea: View {
    let title: String
    let placeholder: String
    @Binding var value: String
    var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            AppText(title, role: .caption)
            TextField(placeholder, text: $value, axis: .vertical)
                .font(.body)
                .lineLimit(3...8)
                .padding(TripTheme.Space.standard)
                .accessibilityLabel(title)
                .focused($focused)
                .modifier(AppFieldSurface(focused: focused, invalid: error != nil))
            if let error { AppText(error, role: .caption, color: TripTheme.Palette.danger) }
        }
    }
}

struct AppSecretInput: View {
    let title: String
    let placeholder: String
    @Binding var value: String
    var contentType: UITextContentType = .password
    @State private var focused = false

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            AppText(title, role: .caption)
            SecureTextField(title: title, placeholder: placeholder, contentType: contentType,
                            value: $value, focused: $focused)
                .padding(.horizontal, TripTheme.Space.standard)
                .frame(minHeight: TripTheme.Layout.fieldHeight)
                .modifier(AppFieldSurface(focused: focused, invalid: false))
        }
    }

    private struct SecureTextField: UIViewRepresentable {
        let title: String
        let placeholder: String
        let contentType: UITextContentType
        @Binding var value: String
        @Binding var focused: Bool
        @Environment(\.isEnabled) private var isEnabled

        func makeUIView(context: Context) -> UITextField {
            let field = UITextField()
            field.isSecureTextEntry = true
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.font = .preferredFont(forTextStyle: .body)
            field.adjustsFontForContentSizeCategory = true
            field.placeholder = placeholder
            field.accessibilityLabel = title
            field.delegate = context.coordinator
            field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
            return field
        }

        func updateUIView(_ field: UITextField, context: Context) {
            context.coordinator.input = self
            if field.textContentType != contentType { field.textContentType = contentType }
            if field.text != value { field.text = value }
            field.isEnabled = isEnabled
        }

        func makeCoordinator() -> Coordinator { Coordinator(input: self) }

        @MainActor
        final class Coordinator: NSObject, UITextFieldDelegate {
            var input: SecureTextField

            init(input: SecureTextField) { self.input = input }

            @objc func editingChanged(_ field: UITextField) { input.value = field.text ?? "" }
            func textFieldDidBeginEditing(_ textField: UITextField) { input.focused = true }
            func textFieldDidEndEditing(_ textField: UITextField) { input.focused = false }
        }
    }
}

private struct AppFieldSurface: ViewModifier {
    let focused: Bool
    let invalid: Bool

    func body(content: Content) -> some View {
        content
            .background(.white, in: RoundedRectangle(cornerRadius: TripTheme.Radius.field))
            .overlay {
                RoundedRectangle(cornerRadius: TripTheme.Radius.field)
                    .strokeBorder(invalid ? TripTheme.Palette.danger : focused ? TripTheme.Palette.action : TripTheme.Palette.border,
                                  lineWidth: focused || invalid ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }
}

struct AppChoice: View {
    enum Kind { case checkbox, radio }
    let title: String
    let kind: Kind
    let selected: Bool
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: TripTheme.Space.medium) {
                Image(systemName: symbol)
                    .foregroundStyle(selected ? TripTheme.Palette.action : TripTheme.Palette.secondaryText)
                    .accessibilityHidden(true)
                AppText(title)
                Spacer(minLength: 0)
            }
            .frame(minHeight: TripTheme.Layout.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(selected ? "已选" : "未选")
    }

    private var symbol: String {
        switch (kind, selected) {
        case (.checkbox, false): "square"
        case (.checkbox, true): "checkmark.square.fill"
        case (.radio, false): "circle"
        case (.radio, true): "largecircle.fill.circle"
        }
    }
}

struct AppSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { AppText(title) }
            .toggleStyle(.switch)
            .tint(TripTheme.Palette.success)
            .frame(minHeight: TripTheme.Layout.hitTarget)
    }
}

struct AppSelect: View {
    let title: String
    let options: [String]
    @Binding var value: String?
    @State private var open = false
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: TripTheme.Space.small) {
            AppText(title, role: .caption)
            AppButton(title: value ?? "请选择", icon: "chevron.down", variant: .secondary) {
                search = ""
                open = true
            }
            .accessibilityLabel(title)
            .accessibilityValue(value ?? "未选择")
        }
        .sheet(isPresented: $open) {
            AppSheet(title: title) {
                AppInput(title: "搜索选项", placeholder: "查找", value: $search, search: true)
                if visibleOptions.isEmpty {
                    AppStateView(title: "没有匹配的选项", icon: "magnifyingglass")
                } else {
                    ForEach(visibleOptions, id: \.self) { option in
                        AppChoice(title: option, kind: .radio, selected: value == option) {
                            value = option
                            open = false
                        }
                    }
                }
            }
        }
    }

    private var visibleOptions: [String] {
        search.isEmpty ? options : options.filter { $0.localizedCaseInsensitiveContains(search) }
    }
}
