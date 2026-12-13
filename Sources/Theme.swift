import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

private func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
    })
}

/// Design tokens. Quiet, warm neutrals with one accent used sparingly.
enum Theme {
    static let background = dynamic(0xFAF9F6, 0x1C1C1B)
    static let sidebar = dynamic(0xF4F3EF, 0x161615)
    static let userBubble = dynamic(0xF0EEE9, 0x2C2C2A)
    static let composer = dynamic(0xFFFFFF, 0x262625)
    static let composerBorder = dynamic(0xE7E5DF, 0x353533)
    static let codeBackground = dynamic(0xF4F3EF, 0x141413)
    static let codeHeader = dynamic(0xF4F3EF, 0x141413)
    static let accent = dynamic(0xC96442, 0xD97757)
    static let textPrimary = dynamic(0x1A1A19, 0xEDECE8)
    static let textSecondary = dynamic(0x7A786F, 0x8F8D86)
    static let textTertiary = dynamic(0xA9A79F, 0x62615C)
    static let divider = dynamic(0xEAE8E2, 0x2E2E2C)

    /// Hairline used for every border, so the UI feels light.
    static let hairline: CGFloat = 0.5

    enum Radius {
        static let small: CGFloat = 10
        static let medium: CGFloat = 14
        static let large: CGFloat = 22
    }

    /// One spring for the whole app keeps motion consistent.
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let quick = Animation.easeOut(duration: 0.18)
}

/// Subtle press feedback: shrink a little and dim, then spring back.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

/// Fade + small rise, used when content appears.
extension AnyTransition {
    static var rise: AnyTransition {
        .opacity.combined(with: .offset(y: 8))
    }
}
