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

/// Small version of the app's "C" mark.
private struct Mark: View {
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
            .widgetURL(URL(string: "clay://new"))

        case .systemMedium:
            HStack(spacing: 12) {
                Link(destination: URL(string: "clay://new")!) {
                    tile(icon: "square.and.pencil", title: "แชตใหม่")
                }
                Link(destination: URL(string: "clay://voice")!) {
                    tile(icon: "waveform", title: "คุยด้วยเสียง")
                }
            }

        default:
            VStack(alignment: .leading, spacing: 0) {
                Mark(size: 26)
                Spacer()
                Text("ถาม Clay")
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                    .foregroundStyle(WidgetColors.cream)
                Text("แตะเพื่อเริ่มแชต")
                    .font(.caption)
                    .foregroundStyle(WidgetColors.cream.opacity(0.75))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .widgetURL(URL(string: "clay://new"))
        }
    }

    private func tile(icon: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(WidgetColors.accentDeep)
                .frame(width: 44, height: 44)
                .background(WidgetColors.cream, in: Circle())
            Spacer()
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(WidgetColors.cream)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct ClayWidget: Widget {
    let kind = "ClayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClayProvider()) { _ in
            ClayWidgetView()
                .containerBackground(for: .widget) {
                    LinearGradient(colors: [WidgetColors.accent, WidgetColors.accentDeep],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
        }
        .configurationDisplayName("Clay")
        .description("เริ่มแชตใหม่หรือคุยด้วยเสียงได้ทันที")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

@main
struct ClayWidgetBundle: WidgetBundle {
    var body: some Widget {
        ClayWidget()
        ClayLiveActivity()
    }
}
