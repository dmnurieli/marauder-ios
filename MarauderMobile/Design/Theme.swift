//
//  Theme.swift
//  Design tokens for the Marauder field console.
//
//  The visual language is "bench instrument": near-black graphite surfaces,
//  hairline rules instead of drop shadows, SF Mono for every value the radio
//  produced, and exactly four signal colours with fixed meanings.
//

import SwiftUI
import UIKit

enum Theme {
    // MARK: Surfaces
    static let ink        = Color(hex: 0x060809)   // root background
    static let surface    = Color(hex: 0x0C1012)   // cards / rails
    static let raised     = Color(hex: 0x131A1D)   // controls, chips
    static let raisedAlt  = Color(hex: 0x1A2226)   // pressed / selected fill
    static let hairline   = Color(hex: 0x1E272B)
    static let hairlineBright = Color(hex: 0x2C3A40)

    // MARK: Text
    static let text       = Color(hex: 0xE9EFF1)
    static let textDim    = Color(hex: 0x93A5AD)
    static let textFaint  = Color(hex: 0x5E7078)

    // MARK: Signal semantics — fixed meanings, never decorative
    static let signal     = Color(hex: 0x35E08B)   // link healthy / passive receive
    static let amber      = Color(hex: 0xFFB224)   // attention / aging / calibrating
    static let danger     = Color(hex: 0xFF5A4E)   // transmit / failed / crashed
    static let cyan       = Color(hex: 0x5AC8F5)   // selection / information

    // MARK: Type
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default)
    }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    static let microLabel = Font.system(size: 10.5, weight: .semibold, design: .default)
    static let label      = Font.system(size: 12, weight: .semibold, design: .default)
    static let body       = Font.system(size: 15, weight: .regular, design: .default)

    // MARK: Metrics
    static let pad: CGFloat = 18
    static let cardRadius: CGFloat = 16
    static let gutter: CGFloat = 12
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

// MARK: - Reusable surface treatment

struct InstrumentCard: ViewModifier {
    var padding: CGFloat = 16
    var radius: CGFloat = Theme.cardRadius
    var fill: Color = Theme.surface
    var border: Color = Theme.hairline

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
    }
}

extension View {
    func instrumentCard(padding: CGFloat = 16,
                        radius: CGFloat = Theme.cardRadius,
                        fill: Color = Theme.surface,
                        border: Color = Theme.hairline) -> some View {
        modifier(InstrumentCard(padding: padding, radius: radius, fill: fill, border: border))
    }
}

// MARK: - Micro label

struct MicroLabel: View {
    var text: String
    var color: Color = Theme.textFaint
    var body: some View {
        Text(text.uppercased())
            .font(Theme.microLabel)
            .tracking(1.3)
            .foregroundStyle(color)
    }
}

// MARK: - Buttons

struct InstrumentButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost }
    var kind: Kind = .secondary
    var tint: Color = Theme.text

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let base: Color = {
            switch kind {
            case .primary: return tint
            case .secondary: return Theme.raised
            case .ghost: return .clear
            }
        }()
        return configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(kind == .primary ? Theme.ink : (kind == .ghost ? Theme.textDim : Theme.text))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 42)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(base.opacity(configuration.isPressed ? 0.75 : (isEnabled ? 1 : 0.45)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(kind == .secondary ? Theme.hairlineBright : .clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Haptics

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func select() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }
    static func fire() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

// MARK: - Small observed preferences

@MainActor
@Observable
final class Appearance {
    var haptics: Bool = true
    var showRawLogInReconFeed: Bool = false
}
