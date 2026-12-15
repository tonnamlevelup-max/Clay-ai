import SwiftUI
import UIKit
import AVFoundation

// Beta: sounds, animation and visual effects. Everything here can be turned off in Settings → Appearance.

enum FX {
    private static var d: UserDefaults { .standard }
    static var enabled: Bool { d.object(forKey: "fxEnabled") as? Bool ?? true }
    static var sounds: Bool { enabled && (d.object(forKey: "fxSounds") as? Bool ?? true) }
    static var streamHaptics: Bool { enabled && (d.object(forKey: "fxStreamHaptics") as? Bool ?? true) }
    static var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    /// Motion effects are on and the user hasn't asked iOS to reduce motion.
    static var motion: Bool { enabled && !reduceMotion }

    static let clay = Color(red: 0.79, green: 0.39, blue: 0.26)
    static let rose = Color(red: 0.93, green: 0.36, blue: 0.55)
    static let violet = Color(red: 0.55, green: 0.40, blue: 0.95)
    static let sky = Color(red: 0.30, green: 0.62, blue: 1.0)
    static let gold = Color(red: 0.98, green: 0.73, blue: 0.30)
}

// MARK: - Sounds (made in code: no audio files)

@MainActor
final class SoundFX {
    static let shared = SoundFX()

    enum Sound: CaseIterable { case send, reply, image, voiceOn, voiceOff, success, error }

    private var players: [Sound: AVAudioPlayer] = [:]
    private var lastPlayed: [Sound: Date] = [:]

    func play(_ s: Sound) {
        guard FX.sounds else { return }
        // Voice mode and calls own the audio; stay quiet there.
        if UIApplication.shared.isIdleTimerDisabled { return }
        if let last = lastPlayed[s], Date().timeIntervalSince(last) < 0.25 { return }
        // Don't talk over read-aloud; otherwise use the "ambient" session so the silent switch mutes us.
        if Speaker.shared.speakingID != nil { return }
        let session = AVAudioSession.sharedInstance()
        if session.category != .ambient {
            try? session.setCategory(.ambient, options: [.mixWithOthers])
        }
        lastPlayed[s] = Date()
        if players[s] == nil, let p = try? AVAudioPlayer(data: Self.wav(for: s)) {
            p.volume = 0.32
            p.prepareToPlay()
            players[s] = p
        }
        guard let p = players[s] else { return }
        p.currentTime = 0
        p.play()
    }

    /// (frequency Hz, start s, length s, loudness)
    private static func notes(_ s: Sound) -> [(Double, Double, Double, Double)] {
        switch s {
        case .send: return [(740, 0, 0.07, 0.6), (1108, 0.045, 0.10, 0.5)]
        case .reply: return [(880, 0, 0.22, 0.45), (1318.5, 0.09, 0.32, 0.4)]
        case .image: return [(1046.5, 0, 0.16, 0.4), (1318.5, 0.07, 0.16, 0.4), (1568, 0.14, 0.18, 0.4), (2093, 0.21, 0.32, 0.35)]
        case .voiceOn: return [(659.3, 0, 0.12, 0.5), (987.8, 0.08, 0.22, 0.5)]
        case .voiceOff: return [(987.8, 0, 0.12, 0.5), (659.3, 0.08, 0.24, 0.45)]
        case .success: return [(523.3, 0, 0.18, 0.4), (659.3, 0.08, 0.18, 0.4), (784, 0.16, 0.2, 0.4), (1046.5, 0.24, 0.42, 0.4)]
        case .error: return [(392, 0, 0.16, 0.5), (311.1, 0.13, 0.28, 0.5)]
        }
    }

    private static func wav(for s: Sound) -> Data {
        let rate = 44_100.0
        let list = notes(s)
        let total = (list.map { $0.1 + $0.2 }.max() ?? 0.3) + 0.05
        let count = Int(total * rate)
        var samples = [Double](repeating: 0, count: count)
        for (freq, start, length, amp) in list {
            let s0 = Int(start * rate), n = Int(length * rate)
            for i in 0..<n where s0 + i < count {
                let t = Double(i) / rate
                let attack = min(1, t / 0.004)
                let env = attack * exp(-t * 5.5 / length)
                // A soft bell: sine plus a quiet overtone.
                let v = sin(2 * .pi * freq * t) + 0.18 * sin(2 * .pi * freq * 2.01 * t) + 0.06 * sin(2 * .pi * freq * 3 * t)
                samples[s0 + i] += v * env * amp
            }
        }
        let peak = max(samples.map { abs($0) }.max() ?? 1, 1)
        var pcm = Data(capacity: count * 2)
        for v in samples {
            let x = Int16(max(-1, min(1, v / peak * 0.9)) * 32_000)
            withUnsafeBytes(of: x.littleEndian) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        d.append(contentsOf: Array("WAVE".utf8)); d.append(contentsOf: Array("fmt ".utf8))
        u32(16); u16(1); u16(1); u32(44_100); u32(88_200); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        d.append(pcm)
        return d
    }
}

// MARK: - Haptic ticks while text streams in

@MainActor
enum StreamHaptics {
    private static let gen = UIImpactFeedbackGenerator(style: .soft)
    private static var last = Date.distantPast

    static func tick() {
        guard FX.streamHaptics, Date().timeIntervalSince(last) > 0.09 else { return }
        last = Date()
        gen.impactOccurred(intensity: 0.32)
    }
}

// MARK: - Smooth streaming: text arrives at an even pace and the newest line fades in

struct SmoothStream<Content: View>: View {
    let text: String
    let streaming: Bool
    @ViewBuilder var content: (String) -> Content

    @State private var shown = 0
    @State private var target = 0

    var body: some View {
        let on = streaming && FX.motion
        content(on ? String(text.prefix(shown)) : text)
            .mask {
                if on {
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .black.opacity(0.15)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 26)
                    }
                } else {
                    Rectangle()
                }
            }
            .onAppear { target = text.count }
            .onChange(of: text.count) { target = text.count }
            .task(id: on) {
                guard on else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 33_000_000)
                    if shown < target {
                        let step = max(1, (target - shown) / 7)
                        shown = min(target, shown + step)
                        StreamHaptics.tick()
                    }
                }
            }
    }
}

// MARK: - Clay mark that moves while thinking

struct ClayThinking: View {
    var size: CGFloat = 22
    @Environment(\.chatTheme) private var chatTheme

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            let sweep = 0.30 + 0.10 * sin(t * 2.4)          // how open the C is
            let spin = Angle.degrees((t * 140).truncatingRemainder(dividingBy: 360))
            ZStack {
                Circle()
                    .trim(from: 0.5 - sweep, to: 0.5 + sweep)
                    .stroke(chatTheme.accent, style: StrokeStyle(lineWidth: size * 0.16, lineCap: .round))
                    .frame(width: size * 0.62, height: size * 0.62)
                Circle()
                    .fill(chatTheme.accent)
                    .frame(width: size * 0.17, height: size * 0.17)
                    .offset(x: size * 0.31)
                    .scaleEffect(0.75 + 0.35 * (0.5 + 0.5 * sin(t * 4.8)))
            }
            .rotationEffect(spin)
            .frame(width: size, height: size)
        }
        .frame(height: 22, alignment: .leading)
    }
}

// MARK: - Picture develops out of the dot grid

struct DotRevealImage: View {
    let image: UIImage
    var duration: Double = 1.5
    @State private var start = Date()
    @State private var done = false

    private let dot = Color(red: 0.36, green: 0.52, blue: 1.0)

    var body: some View {
        let picture = Image(uiImage: image).resizable().scaledToFit()
        if done || !FX.motion {
            picture
        } else {
            TimelineView(.animation) { tl in
                let p = min(1, tl.date.timeIntervalSince(start) / duration)
                picture
                    .mask(Canvas { ctx, size in reveal(ctx, size, p) })
                    .overlay(Canvas { ctx, size in grid(ctx, size, p) }.allowsHitTesting(false))
            }
            .onAppear {
                start = Date()
                DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { done = true }
            }
        }
    }

    private func noise(_ c: Int, _ r: Int) -> Double {
        let x = sin(Double(c) * 12.9898 + Double(r) * 78.233) * 43758.5453
        return x - floor(x)
    }

    private func reveal(_ ctx: GraphicsContext, _ size: CGSize, _ p: Double) {
        if p >= 1 { ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black)); return }
        let gap: CGFloat = 12
        let cols = Int(size.width / gap) + 1, rows = Int(size.height / gap) + 1
        let cx = Double(size.width) / 2, cy = Double(size.height) / 2
        let maxD = sqrt(cx * cx + cy * cy)
        for r in 0...rows {
            for c in 0...cols {
                let x = CGFloat(c) * gap, y = CGFloat(r) * gap
                let dist = sqrt(pow(Double(x) - cx, 2) + pow(Double(y) - cy, 2)) / maxD
                let delay = dist * 0.45 + noise(c, r) * 0.25
                let local = max(0, min(1, (p - delay * 0.75) / 0.35))
                guard local > 0 else { continue }
                let rad = gap * 0.78 * CGFloat(local)
                ctx.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)), with: .color(.black))
            }
        }
    }

    private func grid(_ ctx: GraphicsContext, _ size: CGSize, _ p: Double) {
        let fade = max(0, 1 - p * 1.4)
        guard fade > 0 else { return }
        let gap: CGFloat = 20
        var y: CGFloat = gap / 2
        while y < size.height {
            var x: CGFloat = gap / 2
            while x < size.width {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(dot.opacity(0.5 * fade)))
                x += gap
            }
            y += gap
        }
    }
}

// MARK: - Glowing edge while Clay works for you (like Siri)

struct WorkingGlow: View {
    var active: Bool

    var body: some View {
        ZStack {
            if active && FX.enabled {
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    let angle = Angle.degrees((t * 70).truncatingRemainder(dividingBy: 360))
                    let colors = [FX.clay, FX.rose, FX.violet, FX.sky, FX.gold, FX.clay]
                    let g = AngularGradient(colors: colors, center: .center, angle: angle)
                    let breathe = 0.75 + 0.25 * sin(t * 2)
                    ZStack {
                        RoundedRectangle(cornerRadius: 54, style: .continuous)
                            .strokeBorder(g, lineWidth: 14)
                            .blur(radius: 18)
                            .opacity(0.85 * breathe)
                        RoundedRectangle(cornerRadius: 54, style: .continuous)
                            .strokeBorder(g, lineWidth: 3.5)
                            .blur(radius: 1.5)
                            .opacity(0.9)
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.6), value: active)
    }
}

// MARK: - Liquid voice orb

struct LiquidOrb: View {
    /// 0…1, how loud it is right now.
    var level: CGFloat
    var color: Color
    var active: Bool = true
    var diameter: CGFloat = 200

    var body: some View {
        let lvl: Double = active ? Double(level) : 0
        let tint: Color = color
        return TimelineView(.animation) { tl in
            Canvas { ctx, size in
                LiquidOrb.draw(ctx, size, tl.date.timeIntervalSinceReferenceDate, lvl, tint)
            }
        }
        .frame(width: diameter * 1.4, height: diameter * 1.4)
        .opacity(active ? 1 : 0.55)
    }

    private static func blob(center: CGPoint, radius: Double, amp: Double, t: Double, layer: Double) -> Path {
        var path = Path()
        for i in 0...120 {
            let a: Double = Double(i) / 120.0 * 2.0 * Double.pi
            let w1: Double = sin(a * 3.0 + t * (1.3 + layer * 0.4) + layer * 1.7) * 0.55
            let w2: Double = sin(a * 5.0 - t * (2.1 + layer * 0.3) + layer) * 0.30
            let w3: Double = sin(a * 2.0 + t * 0.7) * 0.15
            let r: Double = radius + amp * (w1 + w2 + w3)
            let x: CGFloat = center.x + CGFloat(cos(a) * r)
            let y: CGFloat = center.y + CGFloat(sin(a) * r)
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.closeSubpath()
        return path
    }

    private static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double, _ lvl: Double, _ tint: Color) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let base: Double = Double(min(size.width, size.height)) * 0.31
        let colors: [Color] = [FX.violet, FX.rose, tint]
        for layer in 0..<3 {
            let L: Double = Double(layer)
            let amp: Double = base * (0.035 + 0.16 * lvl) * (1.25 - L * 0.25)
            let radius: Double = base * (1.22 - L * 0.11) * (1.0 + lvl * 0.12)
            let path = blob(center: center, radius: radius, amp: amp, t: t, layer: L)
            var layerCtx = ctx
            if layer < 2 { layerCtx.addFilter(.blur(radius: CGFloat(14 - layer * 6))) }
            layerCtx.opacity = layer == 2 ? 1.0 : 0.45
            let inner: Color = colors[layer].opacity(0.95)
            let outer: Color = colors[layer].opacity(layer == 2 ? 0.75 : 0.2)
            let gradCenter = CGPoint(x: center.x - CGFloat(base * 0.3), y: center.y - CGFloat(base * 0.35))
            layerCtx.fill(path, with: .radialGradient(Gradient(colors: [inner, outer]), center: gradCenter,
                                                      startRadius: 4, endRadius: CGFloat(radius * 1.3)))
        }
        let hl = CGRect(x: center.x - CGFloat(base * 0.55), y: center.y - CGFloat(base * 0.7),
                        width: CGFloat(base * 0.7), height: CGFloat(base * 0.45))
        var hctx = ctx
        hctx.addFilter(.blur(radius: 10))
        hctx.fill(Path(ellipseIn: hl), with: .color(.white.opacity(0.28)))
    }
}

// MARK: - Confetti

struct ConfettiBurst: View {
    let trigger: Int

    private struct Bit {
        var x: Double, y: Double, vx: Double, vy: Double, spin: Double, size: Double, color: Color, wide: Bool
    }

    @State private var bits: [Bit] = []
    @State private var start = Date()

    private static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ bits: [Bit], _ t: Double) {
        let fade: Double = max(0, 1.0 - max(0, t - 1.6) / 0.8)
        for b in bits {
            let x: Double = (b.x + b.vx * t) * Double(size.width)
            let y: Double = (b.y + b.vy * t + 0.55 * t * t) * Double(size.height)
            var c = ctx
            c.translateBy(x: CGFloat(x), y: CGFloat(y))
            c.rotate(by: .radians(b.spin * t))
            let w: Double = b.wide ? b.size * 1.8 : b.size
            let rect = CGRect(x: -w / 2, y: -b.size / 2, width: w, height: b.size * 0.6)
            c.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(b.color.opacity(fade)))
        }
    }

    var body: some View {
        ZStack {
            if !bits.isEmpty {
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in
                        ConfettiBurst.draw(ctx, size, bits, tl.date.timeIntervalSince(start))
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: trigger) {
            guard FX.motion else { return }
            let palette = [FX.clay, FX.gold, FX.sky, FX.rose, FX.violet, Color.green]
            bits = (0..<70).map { _ in
                Bit(x: Double.random(in: 0.35...0.65), y: 0.42,
                    vx: Double.random(in: -0.45...0.45), vy: Double.random(in: -0.95 ... -0.35),
                    spin: Double.random(in: -9...9), size: Double.random(in: 6...10),
                    color: palette.randomElement()!, wide: Bool.random())
            }
            start = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { bits = [] }
        }
    }
}

// MARK: - Slow-moving colour background (Aurora chat theme)

struct AuroraBackground: View {
    @Environment(\.colorScheme) private var scheme

    private static func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double, _ dark: Bool) {
        let w: Double = Double(size.width), h: Double = Double(size.height)
        let bg: Color = dark ? Color(red: 0.07, green: 0.06, blue: 0.10) : Color(red: 0.99, green: 0.97, blue: 0.95)
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(bg))
        var blur = ctx
        blur.addFilter(.blur(radius: 70))
        let blobs: [(Color, Double, Double, Double)] = [
            (FX.clay, 0.25, 0.20, 0.0), (FX.violet, 0.80, 0.30, 1.7),
            (FX.sky, 0.30, 0.75, 3.1), (FX.rose, 0.75, 0.85, 4.4)
        ]
        let alpha: Double = dark ? 0.30 : 0.22
        for (color, bx, by, phase) in blobs {
            let x: Double = (bx + 0.18 * sin(t * 1.3 + phase)) * w
            let y: Double = (by + 0.12 * cos(t * 1.1 + phase * 1.3)) * h
            let r: Double = max(w, h) * (0.32 + 0.05 * sin(t * 2 + phase))
            let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
            blur.fill(Path(ellipseIn: rect), with: .color(color.opacity(alpha)))
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate * 0.12
            Canvas { ctx, size in
                AuroraBackground.draw(ctx, size, t, scheme == .dark)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Little sky for the empty chat (changes with the time of day)

struct TimeOfDayScene: View {
    var size: CGFloat = 64

    private enum Part { case morning, day, evening, night }

    private var part: Part {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: return .morning
        case 11..<17: return .day
        case 17..<19: return .evening
        default: return .night
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !FX.motion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, sz in draw(ctx, sz, t) }
        }
        .frame(width: size * 1.6, height: size)
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    private func draw(_ ctx: GraphicsContext, _ sz: CGSize, _ t: Double) {
        let w: CGFloat = sz.width, h: CGFloat = sz.height
        let tt: CGFloat = CGFloat(t)
        switch part {
        case .morning, .day:
            let sunR: CGFloat = h * 0.24
            let center: CGPoint = part == .morning ? CGPoint(x: w * 0.42, y: h * 0.52) : CGPoint(x: w / 2, y: h / 2)
            for i in 0..<12 {
                let a: CGFloat = CGFloat(i) / 12 * 2 * .pi + tt * 0.25
                let inner: CGFloat = sunR * 1.35
                let outer: CGFloat = sunR * (1.75 + 0.12 * sin(tt * 2 + CGFloat(i)))
                var p = Path()
                p.move(to: CGPoint(x: center.x + cos(a) * inner, y: center.y + sin(a) * inner))
                p.addLine(to: CGPoint(x: center.x + cos(a) * outer, y: center.y + sin(a) * outer))
                ctx.stroke(p, with: .color(FX.gold.opacity(0.8)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }
            var glow = ctx
            glow.addFilter(.blur(radius: 8))
            glow.fill(Path(ellipseIn: circle(center, sunR * 1.3)), with: .color(FX.gold.opacity(0.35)))
            let top = CGPoint(x: center.x, y: center.y - sunR), bottom = CGPoint(x: center.x, y: center.y + sunR)
            ctx.fill(Path(ellipseIn: circle(center, sunR)),
                     with: .linearGradient(Gradient(colors: [FX.gold, FX.clay]), startPoint: top, endPoint: bottom))
            if part == .day {
                let dx: CGFloat = (tt * 6).truncatingRemainder(dividingBy: w + 60) - 30
                cloud(ctx, x: Double(dx), y: Double(h * 0.70), s: Double(h * 0.16))
            }
        case .evening:
            let r: CGFloat = h * 0.30
            let horizon: CGFloat = h * 0.68
            let sunCenter = CGPoint(x: w / 2, y: horizon - r * (0.7 + 0.05 * sin(tt)) + r)
            var clip = ctx
            clip.clip(to: Path(CGRect(x: 0, y: 0, width: w, height: horizon)))
            clip.fill(Path(ellipseIn: circle(sunCenter, r)),
                      with: .linearGradient(Gradient(colors: [FX.gold, FX.rose]),
                                            startPoint: CGPoint(x: w / 2, y: horizon - r), endPoint: CGPoint(x: w / 2, y: horizon)))
            for i in 0..<3 {
                let fi = CGFloat(i)
                let y: CGFloat = horizon + fi * 5 + 2
                var p = Path()
                p.move(to: CGPoint(x: w * 0.2 + fi * 8, y: y))
                p.addLine(to: CGPoint(x: w * 0.8 - fi * 8, y: y))
                ctx.stroke(p, with: .color(FX.clay.opacity(0.55 - Double(i) * 0.15)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        case .night:
            let r: CGFloat = h * 0.26
            let m = CGPoint(x: w * 0.42, y: h * 0.5)
            let bite = CGPoint(x: m.x + r * 0.55, y: m.y - r * 0.25)
            let moon = Path(ellipseIn: circle(m, r)).subtracting(Path(ellipseIn: circle(bite, r)))
            var glow = ctx
            glow.addFilter(.blur(radius: 7))
            glow.fill(moon, with: .color(FX.gold.opacity(0.45)))
            ctx.fill(moon, with: .color(Color(red: 1, green: 0.93, blue: 0.75)))
            let stars: [(CGFloat, CGFloat, Double)] = [(0.72, 0.25, 0), (0.86, 0.55, 1.3), (0.64, 0.78, 2.1), (0.18, 0.22, 2.9), (0.92, 0.18, 3.7)]
            for (sx, sy, ph) in stars {
                let tw: Double = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * 2.2 + ph))
                let s: CGFloat = 2.2 + 1.4 * CGFloat(tw)
                ctx.fill(Path(ellipseIn: circle(CGPoint(x: sx * w, y: sy * h), s / 2)), with: .color(.white.opacity(tw)))
            }
        }
    }

    private func cloud(_ ctx: GraphicsContext, x: Double, y: Double, s: Double) {
        var p = Path()
        p.addEllipse(in: CGRect(x: x, y: y - s * 0.5, width: s * 2.2, height: s))
        p.addEllipse(in: CGRect(x: x + s * 0.5, y: y - s * 1.0, width: s * 1.3, height: s * 1.2))
        p.addEllipse(in: CGRect(x: x + s * 1.1, y: y - s * 0.75, width: s * 1.2, height: s))
        ctx.fill(p, with: .color(.white.opacity(0.9)))
    }
}

// MARK: - New message slides up from the composer

struct EntranceEffect: ViewModifier {
    let isNew: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        let animate = isNew && FX.motion
        content
            .offset(y: animate && !shown ? 34 : 0)
            .scaleEffect(animate && !shown ? 0.94 : 1, anchor: .bottomTrailing)
            .opacity(animate && !shown ? 0 : 1)
            .onAppear {
                guard animate else { return }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { shown = true }
            }
    }
}
