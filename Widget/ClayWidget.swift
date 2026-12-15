import WidgetKit
import SwiftUI

// The widget only opens the app through clay:// links, so it needs no shared data.

struct ClayEntry: TimelineEntry {
    let date: Date
}

struct ClayProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClayEntry { ClayEntry(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (ClayEntry) -> Void) {
        completion(ClayEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClayEntry>) -> Void) {
        completion(Timeline(entries: [ClayEntry(date: Date())], policy: .never))
    }
}

enum WidgetColors {
    static let accent = Color(red: 0.79, green: 0.39, blue: 0.26)
    static let accentDeep = Color(red: 0.69, green: 0.31, blue: 0.18)
    static let cream = Color(red: 0.98, green: 0.96, blue: 0.93)
}

private var isThai: Bool { (Locale.preferredLanguages.first ?? "").hasPrefix("th") }
func W(_ th: String, _ en: String) -> String { isThai ? th : en }

private func link(_ s: String) -> URL { URL(string: "clay://" + s)! }

/// Small version of the app's "C" mark.
struct Mark: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.11, to: 0.89)
                .stroke(WidgetColors.cream, style: StrokeStyle(lineWidth: size * 0.26, lineCap: .round))
                .frame(width: size, height: size)
            Circle()
                .fill(WidgetColors.cream)
                .frame(width: size * 0.26, height: size * 0.26)
                .offset(x: size * 0.5)
        }
        .frame(width: size * 1.3, height: size * 1.3)
    }
}

struct ClayWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 20, weight: .semibold))
            }
            .widgetURL(link("type"))

        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.fill")
                    .font(.system(size: 18, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Clay").font(.headline)
                    Text(W("ถามอะไรก็ได้…", "Ask anything…")).font(.caption)
                }
                Spacer(minLength: 0)
            }
            .widgetURL(link("type"))

        case .accessoryInline:
            Label(W("ถาม Clay", "Ask Clay"), systemImage: "bubble.left.fill")
                .widgetURL(link("type"))

        case .systemMedium:
            HStack(spacing: 12) {
                Link(destination: link("type")) {
                    tile(icon: "square.and.pencil", title: W("ถามเลย", "Ask"))
                }
                Link(destination: link("last")) {
                    tile(icon: "clock.arrow.circlepath", title: W("แชตล่าสุด", "Last chat"))
                }
                Link(destination: link("voice")) {
                    tile(icon: "waveform", title: W("เสียง", "Voice"))
                }
            }

        default:
            VStack(alignment: .leading, spacing: 0) {
                Mark(size: 26)
                Spacer()
                Text(W("ถาม Clay", "Ask Clay"))
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                    .foregroundStyle(WidgetColors.cream)
                Text(W("แตะแล้วพิมพ์ได้เลย", "Tap and start typing"))
                    .font(.caption)
                    .foregroundStyle(WidgetColors.cream.opacity(0.75))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(link("type"))
        }
    }

    private func tile(icon: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(WidgetColors.accentDeep)
                .frame(width: 40, height: 40)
                .background(WidgetColors.cream, in: Circle())
            Spacer()
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(WidgetColors.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Big "Ask Clay…" bar with shortcuts and ready-made questions.
struct ClayQuickView: View {
    @Environment(\.widgetFamily) private var family

    private var prompts: [(String, String)] { [
        ("newspaper", W("สรุปข่าวเด่นวันนี้", "Summarize today's top news")),
        ("fork.knife", W("ช่วยคิดเมนูมื้อเย็นง่ายๆ", "Suggest an easy dinner")),
        ("lightbulb", W("ให้ไอเดียทำอะไรสนุกๆ วันนี้", "Give me a fun idea for today")),
    ] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Link(destination: link("type")) {
                HStack(spacing: 10) {
                    Mark(size: 16)
                    Text(W("ถาม Clay…", "Ask Clay…"))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(WidgetColors.cream.opacity(0.85))
                    Spacer()
                    Image(systemName: "mic.fill")
                        .foregroundStyle(WidgetColors.cream.opacity(0.85))
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(Color.white.opacity(0.16), in: Capsule())
            }
            HStack(spacing: 10) {
                action("square.and.pencil", W("แชตใหม่", "New"), "new")
                action("clock.arrow.circlepath", W("ล่าสุด", "Last"), "last")
                action("waveform", W("เสียง", "Voice"), "voice")
            }
            if family == .systemLarge {
                VStack(alignment: .leading, spacing: 8) {
                    Text(W("ลองถาม", "Try asking"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WidgetColors.cream.opacity(0.7))
                    ForEach(prompts, id: \.1) { p in
                        Link(destination: URL(string: "clay://ask?text=" + (p.1.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""))!) {
                            HStack(spacing: 10) {
                                Image(systemName: p.0).frame(width: 20)
                                Text(p.1).lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.caption)
                            }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(WidgetColors.cream)
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func action(_ icon: String, _ title: String, _ path: String) -> some View {
        Link(destination: link(path)) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(WidgetColors.accentDeep)
                    .frame(width: 38, height: 38)
                    .background(WidgetColors.cream, in: Circle())
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WidgetColors.cream)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// One-tap voice mode (Home Screen and Lock Screen).
struct ClayVoiceView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .semibold))
            }
        default:
            VStack(spacing: 10) {
                Image(systemName: "waveform")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(WidgetColors.accentDeep)
                    .frame(width: 70, height: 70)
                    .background(WidgetColors.cream, in: Circle())
                Text(W("คุยด้วยเสียง", "Talk to Clay"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(WidgetColors.cream)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Jump back into the most recent chat.
struct ClayLastChatView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 19, weight: .semibold))
            }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 18, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Clay").font(.headline)
                    Text(W("คุยต่อจากแชตล่าสุด", "Continue last chat")).font(.caption)
                }
                Spacer(minLength: 0)
            }
        default:
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(WidgetColors.cream)
                Spacer()
                Text(W("แชตล่าสุด", "Last chat"))
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundStyle(WidgetColors.cream)
                Text(W("คุยต่อจากที่ค้างไว้", "Pick up where you left off"))
                    .font(.caption)
                    .foregroundStyle(WidgetColors.cream.opacity(0.75))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

private struct ClayBackground: View {
    var body: some View {
        LinearGradient(colors: [WidgetColors.accent, WidgetColors.accentDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct ClayWidget: Widget {
    let kind = "ClayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClayProvider()) { _ in
            ClayWidgetView().containerBackground(for: .widget) { ClayBackground() }
        }
        .configurationDisplayName("Clay")
        .description(W("ถามเลย แชตล่าสุด หรือคุยด้วยเสียง", "Ask, continue your last chat, or talk"))
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct ClayQuickWidget: Widget {
    let kind = "ClayQuickWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClayProvider()) { _ in
            ClayQuickView().containerBackground(for: .widget) { ClayBackground() }
        }
        .configurationDisplayName(W("ถาม Clay", "Ask Clay"))
        .description(W("ช่องถามพร้อมปุ่มลัดและคำถามแนะนำ", "An ask bar with shortcuts and suggested questions"))
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct ClayVoiceWidget: Widget {
    let kind = "ClayVoiceWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClayProvider()) { _ in
            ClayVoiceView()
                .widgetURL(URL(string: "clay://voice"))
                .containerBackground(for: .widget) { ClayBackground() }
        }
        .configurationDisplayName(W("คุยด้วยเสียง", "Clay Voice"))
        .description(W("แตะเดียวเข้าโหมดเสียง", "One tap to voice mode"))
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct ClayLastChatWidget: Widget {
    let kind = "ClayLastChatWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClayProvider()) { _ in
            ClayLastChatView()
                .widgetURL(URL(string: "clay://last"))
                .containerBackground(for: .widget) { ClayBackground() }
        }
        .configurationDisplayName(W("แชตล่าสุด", "Last chat"))
        .description(W("กลับไปคุยต่อจากแชตล่าสุด", "Jump back into your latest chat"))
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct ClayWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClayWidget()
        ClayQuickWidget()
        ClayVoiceWidget()
        ClayLastChatWidget()
        ClayLiveActivity()
    }
}
