import ActivityKit
import SwiftUI
import WidgetKit

// Keep this struct identical to the one in Sources/LiveActivity.swift (the app and the widget each compile a copy).
struct ClayActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var title: String
        var detail: String
        var symbol: String
        var step: Int
        var endDate: Date?
        var done: Bool
        var failed: Bool
    }

    /// "timer", "browser" or "reply".
    var kind: String
    var startedAt: Date
}

/// Clay on the Lock Screen and in the Dynamic Island: timers, browser tasks and replies.
struct ClayLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClayActivityAttributes.self) { context in
            ClayActivityLockScreen(context: context)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(WidgetColors.accent)
                .widgetURL(URL(string: "clay://back"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ClayActivityIcon(state: context.state, isStale: context.isStale, size: 40)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ClayActivityTrailing(context: context, large: true)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(ClayActivityText.detail(context))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: ClayActivityText.symbol(context.state, isStale: context.isStale))
                    .foregroundStyle(WidgetColors.accent)
            } compactTrailing: {
                ClayActivityTrailing(context: context, large: false)
            } minimal: {
                Image(systemName: ClayActivityText.symbol(context.state, isStale: context.isStale))
                    .foregroundStyle(WidgetColors.accent)
            }
            .widgetURL(URL(string: "clay://back"))
            .keylineTint(WidgetColors.accent)
        }
    }
}

enum ClayActivityText {
    static func symbol(_ s: ClayActivityAttributes.ContentState, isStale: Bool) -> String {
        if s.failed { return "exclamationmark.circle.fill" }
        if s.done || (isStale && s.endDate != nil) { return "checkmark.circle.fill" }
        return s.symbol
    }

    static func detail(_ context: ActivityViewContext<ClayActivityAttributes>) -> String {
        if let end = context.state.endDate, (end <= Date() || context.isStale) && !context.state.done {
            return "⏰ " + context.state.detail
        }
        return context.state.detail
    }
}

struct ClayActivityIcon: View {
    let state: ClayActivityAttributes.ContentState
    let isStale: Bool
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: ClayActivityText.symbol(state, isStale: isStale))
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(state.failed ? Color.orange : WidgetColors.accent))
    }
}

struct ClayActivityTrailing: View {
    let context: ActivityViewContext<ClayActivityAttributes>
    let large: Bool

    var body: some View {
        Group {
            if let end = context.state.endDate, end > Date(), !context.state.done {
                Text(timerInterval: Date()...end, countsDown: true)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: large ? 90 : 52)
            } else if context.state.done || context.state.failed || context.isStale {
                Image(systemName: context.state.failed ? "xmark" : "checkmark")
            } else if context.state.step > 0 {
                Text("\(context.state.step)")
                    .monospacedDigit()
            } else {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(WidgetColors.accent)
            }
        }
        .font(large ? .title3.weight(.semibold) : .caption.weight(.semibold))
        .foregroundStyle(WidgetColors.accent)
    }
}

struct ClayActivityLockScreen: View {
    let context: ActivityViewContext<ClayActivityAttributes>

    var body: some View {
        HStack(spacing: 14) {
            ClayActivityIcon(state: context.state, isStale: context.isStale)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Clay")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(WidgetColors.accent)
                    if context.state.step > 0 && !context.state.done {
                        Text("· \(context.state.step)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(context.state.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(ClayActivityText.detail(context))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if let end = context.state.endDate, end > Date(), !context.state.done {
                Text(timerInterval: Date()...end, countsDown: true)
                    .font(.system(size: 30, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
            }
        }
        .padding(16)
    }
}
