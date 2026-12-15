import SwiftUI
import UIKit

private func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
}

/// Per-chat look, like chat themes in Instagram.
enum ChatTheme: String, CaseIterable, Identifiable, Codable {
    case clay
    case love
    case aurora

    var id: String { rawValue }

    var label: String {
        switch self {
        case .clay: return "Clay"
        case .love: return "Love"
        case .aurora: return "Aurora"
        }
    }

    var subtitle: String {
        switch self {
        case .clay: return tr("ค่าเริ่มต้น เรียบ อุ่น")
        case .love: return tr("ชมพูหวาน มีหัวใจลอย")
        case .aurora: return tr("แสงสีเคลื่อนไหวช้าๆ (Beta)")
        }
    }

    var symbol: String {
        switch self {
        case .clay: return "circle.lefthalf.filled"
        case .love: return "heart.fill"
        case .aurora: return "sparkles"
        }
    }

    var accent: Color {
        switch self {
        case .clay: return Theme.accent
        case .love: return adaptive(0xF0457F, 0xFF6B9D)
        case .aurora: return adaptive(0x7B5CE0, 0xA48BFF)
        }
    }

    var userBubble: AnyShapeStyle {
        switch self {
        case .clay:
            return AnyShapeStyle(Theme.userBubble)
        case .aurora:
            return AnyShapeStyle(LinearGradient(
                colors: [adaptive(0x8E6CF0, 0x7B5CE0), adaptive(0xE0558C, 0xC73E78)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
        case .love:
            return AnyShapeStyle(LinearGradient(
                colors: [adaptive(0xFF8FB8, 0xE0558C), adaptive(0xF5568F, 0xC73E78)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    var userText: Color {
        switch self {
        case .clay: return Theme.textPrimary
        case .love: return .white
        case .aurora: return .white
        }
    }
}

// MARK: - Environment

private struct ChatThemeKey: EnvironmentKey {
    static let defaultValue: ChatTheme = .clay
}

extension EnvironmentValues {
    var chatTheme: ChatTheme {
        get { self[ChatThemeKey.self] }
        set { self[ChatThemeKey.self] = newValue }
    }
}

// MARK: - Backgrounds

struct ChatBackground: View {
    let theme: ChatTheme

    var body: some View {
        ZStack {
            switch theme {
            case .clay:
                Theme.background
            case .aurora:
                AuroraBackground()
            case .love:
                LinearGradient(
                    colors: [adaptive(0xFFE3EE, 0x2A1622), adaptive(0xFFF6F9, 0x1C1517)],
                    startPoint: .top, endPoint: .bottom)
                HeartPattern()
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.45), value: theme)
    }
}

/// A few very faint hearts scattered in the background.
private struct HeartPattern: View {
    private let spots: [(x: CGFloat, y: CGFloat, size: CGFloat, angle: Double)] = [
        (0.08, 0.12, 26, -18), (0.86, 0.08, 18, 14), (0.70, 0.24, 30, -8),
        (0.16, 0.38, 16, 20), (0.92, 0.44, 22, -24), (0.30, 0.58, 28, 10),
        (0.80, 0.66, 18, 18), (0.10, 0.78, 24, -12), (0.58, 0.86, 20, 22),
        (0.90, 0.92, 26, -6)
    ]

    var body: some View {
        GeometryReader { geo in
            ForEach(0..<spots.count, id: \.self) { i in
                let spot = spots[i]
                Image(systemName: "heart.fill")
                    .font(.system(size: spot.size))
                    .foregroundStyle(adaptive(0xF0457F, 0xFF6B9D).opacity(0.07))
                    .rotationEffect(.degrees(spot.angle))
                    .position(x: geo.size.width * spot.x, y: geo.size.height * spot.y)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Floating hearts when sending (Love theme)

struct HeartBurst: View {
    let trigger: Int

    private struct Particle: Identifiable {
        let id = UUID()
        let drift: CGFloat
        let size: CGFloat
        let delay: Double
        let travel: CGFloat
    }

    @State private var particles: [Particle] = []

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ForEach(particles) { p in
                FloatingHeart(drift: p.drift, size: p.size, delay: p.delay, travel: p.travel)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .allowsHitTesting(false)
        .onChange(of: trigger) {
            let batch = (0..<7).map { i in
                Particle(drift: CGFloat.random(in: -70...20),
                         size: CGFloat.random(in: 16...30),
                         delay: Double(i) * 0.07,
                         travel: CGFloat.random(in: 220...380))
            }
            particles.append(contentsOf: batch)
            let ids = Set(batch.map { $0.id })
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                particles.removeAll { ids.contains($0.id) }
            }
        }
    }
}

private struct FloatingHeart: View {
    let drift: CGFloat
    let size: CGFloat
    let delay: Double
    let travel: CGFloat
    @State private var go = false

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: size))
            .foregroundStyle(LinearGradient(colors: [Color(UIColor(hex: 0xFF8FB8)), Color(UIColor(hex: 0xF0457F))],
                                            startPoint: .top, endPoint: .bottom))
            .shadow(color: Color(UIColor(hex: 0xF0457F)).opacity(0.3), radius: 4)
            .scaleEffect(go ? 1.1 : 0.3)
            .offset(x: go ? drift : 0, y: go ? -travel : 0)
            .opacity(go ? 0 : 1)
            .padding(.trailing, 34)
            .padding(.bottom, 76)
            .onAppear {
                withAnimation(.easeOut(duration: 1.7).delay(delay)) { go = true }
            }
    }
}

// MARK: - Big heart on double-tap

struct HeartPop: View {
    let trigger: Int
    var color: Color
    @State private var scale: CGFloat = 0
    @State private var opacity: Double = 0

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 54))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.35), radius: 10)
            .scaleEffect(scale)
            .opacity(opacity)
            .allowsHitTesting(false)
            .onChange(of: trigger) {
                scale = 0.2
                opacity = 1
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { scale = 1.15 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    withAnimation(.easeIn(duration: 0.25)) {
                        scale = 0.9
                        opacity = 0
                    }
                }
            }
    }
}

// MARK: - Reaction badge

struct ReactionBadge: View {
    let emoji: String
    @State private var appeared = false

    var body: some View {
        Text(emoji)
            .font(.system(size: 13))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Theme.composer, in: Capsule())
            .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
            .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
            .scaleEffect(appeared ? 1 : 0.3)
            .onAppear {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { appeared = true }
            }
    }
}

enum Reactions {
    static let all = ["❤️", "😂", "😮", "👍", "🔥", "🙏"]
}
