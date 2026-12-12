import SwiftUI

enum TripTheme {
    enum Palette {
        static let background = Color(hex: 0xF6F9FC)
        static let surface = Color.white
        static let softSurface = Color(hex: 0xEEF5FF)
        static let text = Color(hex: 0x1F2A37)
        static let secondaryText = Color(hex: 0x5B677A)
        static let accent = Color(hex: 0x4B8BFF)
        static let action = Color(hex: 0x0057C0)
        static let actionSurface = Color(hex: 0xEDF0FF)
        static let mintSurface = Color(hex: 0xB6FFEE)
        static let mint = Color(hex: 0x3FD6BE)
        static let border = Color(hex: 0xE8EDF5)
        static let danger = Color(hex: 0xAD2E41)
        static let dangerSurface = Color(hex: 0xFFEDEC)
        static let success = Color(hex: 0x006B5D)
        static let successSurface = Color(hex: 0xC0FFD7)

        static var aiGradient: LinearGradient {
            LinearGradient(
                colors: [Color(hex: 0x69A8FF), Color(hex: 0x7B8CFF), Color(hex: 0x65E4D8)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }

        static var heroWash: LinearGradient {
            LinearGradient(colors: [actionSurface, surface, mintSurface.opacity(0.68)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    enum Space {
        static let xs: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let standard: CGFloat = 16
        static let gutter: CGFloat = 20
        static let large: CGFloat = 24
        static let section: CGFloat = 32
    }

    enum Radius {
        static let button: CGFloat = 14
        static let field: CGFloat = 18
        static let card: CGFloat = 24
        static let hero: CGFloat = 28
    }

    enum Layout {
        static let hitTarget: CGFloat = 44
        static let buttonHeight: CGFloat = 48
        static let largeButtonHeight: CGFloat = 56
        static let fieldHeight: CGFloat = 52
        static let maxContentWidth: CGFloat = 560
    }

    enum Depth {
        static let shadow = Palette.text.opacity(0.07)
        static let radius: CGFloat = 12
        static let offset: CGFloat = 4
        static let overlay = 1.0
    }

    enum Motion {
        static let press: Double = 0.15
        static let feedback: Double = 0.25
        static let breathe: Double = 2.1
    }
}

enum AppType {
    case headline, section, card, body, caption

    var points: CGFloat {
        switch self {
        case .headline: 28
        case .section: 22
        case .card: 18
        case .body: 16
        case .caption: 14
        }
    }

    var relativeTo: Font.TextStyle {
        switch self {
        case .headline: .title
        case .section: .title2
        case .card: .headline
        case .body: .body
        case .caption: .subheadline
        }
    }

    var weight: Font.Weight {
        switch self {
        case .headline, .section: .bold
        case .card: .semibold
        case .body, .caption: .regular
        }
    }
}

struct AppText: View {
    let text: String
    let role: AppType
    let color: Color
    @ScaledMetric private var points: CGFloat

    init(_ text: String, role: AppType = .body, color: Color = TripTheme.Palette.text) {
        self.text = text
        self.role = role
        self.color = color
        _points = ScaledMetric(wrappedValue: role.points, relativeTo: role.relativeTo)
    }

    var body: some View {
        Text(text).font(.system(size: points, weight: role.weight)).foregroundStyle(color)
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255)
    }
}
