import SwiftUI
import UIKit

/// Animated intro shown every time the app launches: the jasmine logo blooms, then fades into the app.
struct SplashView: View {
    var onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tile = false
    @State private var draw: CGFloat = 0
    @State private var dot = false
    @State private var title = false
    @State private var leaving = false

    private let size: CGFloat = 104

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 20) {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(ClayMark.tileGradient)
                        .frame(width: size, height: size)
                        .shadow(color: .black.opacity(0.10), radius: 12, y: 5)
                        .scaleEffect(tile ? 1 : 0.82)
                        .opacity(tile ? 1 : 0)

                    ClayMark(size: size, progress: draw, dot: dot)
                }
                .frame(width: size, height: size)

                Text("Clay")
                    .font(.system(size: 30, weight: .regular, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                    .opacity(title ? 1 : 0)
                    .offset(y: title ? 0 : 6)
            }
            .scaleEffect(leaving ? 1.06 : 1)
            .opacity(leaving ? 0 : 1)

            VStack(spacing: 2) {
                Spacer()
                Text("from")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                Text("Claycover'Teams")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.bottom, 24)
            .opacity(title && !leaving ? 1 : 0)
        }
        .onAppear(perform: run)
    }

    private func run() {
        if reduceMotion {
            tile = true; draw = 1; dot = true; title = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { finish() }
            return
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { tile = true }
        withAnimation(.easeInOut(duration: 0.7).delay(0.12)) { draw = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { dot = true }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            withAnimation(.easeOut(duration: 0.45)) { title = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { finish() }
    }

    private func finish() {
        withAnimation(.easeIn(duration: 0.28)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { onFinish() }
    }
}
