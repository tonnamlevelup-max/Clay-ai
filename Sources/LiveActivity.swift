import ActivityKit
import Foundation
import UIKit

// Keep this struct identical to the one in Widget/ClayActivity.swift (the app and the widget each compile a copy).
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

/// Starts, updates and ends Clay's Live Activities (Lock Screen + Dynamic Island).
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private var timers: [String: Activity<ClayActivityAttributes>] = [:]   // notification id → activity
    private var browser: Activity<ClayActivityAttributes>?
    private var reply: Activity<ClayActivityAttributes>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    private init() {}

    private var enabled: Bool {
        (UserDefaults.standard.object(forKey: "liveActivitiesEnabled") as? Bool ?? true)
            && ActivityAuthorizationInfo().areActivitiesEnabled
    }

    private func start(kind: String, state: ClayActivityAttributes.ContentState, stale: Date? = nil) -> Activity<ClayActivityAttributes>? {
        guard enabled else { return nil }
        let attributes = ClayActivityAttributes(kind: kind, startedAt: Date())
        return try? Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: stale), pushType: nil)
    }

    private func update(_ activity: Activity<ClayActivityAttributes>?, _ state: ClayActivityAttributes.ContentState) {
        guard let activity = activity else { return }
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    private func end(_ activity: Activity<ClayActivityAttributes>?, _ state: ClayActivityAttributes.ContentState?, after seconds: TimeInterval) {
        guard let activity = activity else { return }
        let content = state.map { ActivityContent(state: $0, staleDate: nil) }
        let policy: ActivityUIDismissalPolicy = seconds <= 0 ? .immediate : .after(Date().addingTimeInterval(seconds))
        Task { await activity.end(content, dismissalPolicy: policy) }
    }

    // MARK: Timers and alarms

    func startTimer(id: String, title: String, end: Date, isAlarm: Bool) {
        // Live Activities last up to 8 hours.
        guard end.timeIntervalSinceNow < 8 * 3600 else { return }
        let state = ClayActivityAttributes.ContentState(title: title, detail: isAlarm ? tr("ปลุก") : tr("จับเวลา"),
                                                        symbol: isAlarm ? "alarm.fill" : "timer", step: 0,
                                                        endDate: end, done: false, failed: false)
        if let a = start(kind: "timer", state: state, stale: end) { timers[id] = a }
    }

    func endTimer(id: String) {
        end(timers.removeValue(forKey: id), nil, after: 0)
    }

    // MARK: Browser tasks

    func browserStarted(task: String) {
        end(browser, nil, after: 0)
        browser = start(kind: "browser", state: .init(title: tr("Clay กำลังใช้เบราว์เซอร์"), detail: task,
                                                      symbol: "globe", step: 0, endDate: nil, done: false, failed: false))
    }

    func browserProgress(step: Int, text: String) {
        update(browser, .init(title: tr("Clay กำลังใช้เบราว์เซอร์"), detail: text, symbol: "globe",
                              step: step, endDate: nil, done: false, failed: false))
    }

    func browserNeedsYou(_ text: String) {
        update(browser, .init(title: tr("🙋 ต้องการให้คุณช่วย"), detail: text, symbol: "hand.raised.fill",
                              step: 0, endDate: nil, done: false, failed: false))
    }

    func browserFinished(ok: Bool, summary: String) {
        let text = summary.count > 120 ? String(summary.prefix(120)) + "…" : summary
        end(browser, .init(title: ok ? tr("เบราว์เซอร์ทำเสร็จแล้ว") : tr("เบราว์เซอร์ทำไม่สำเร็จ"), detail: text,
                           symbol: "globe", step: 0, endDate: nil, done: ok, failed: !ok), after: 15 * 60)
        browser = nil
    }

    // MARK: Replies (when you leave Clay while it's still writing)

    func replyContinuesInBackground() {
        guard reply == nil else { return }
        reply = start(kind: "reply", state: .init(title: tr("Clay กำลังตอบ…"), detail: tr("กลับมาดูคำตอบได้เลยเมื่อเสร็จ"),
                                                  symbol: "ellipsis.bubble.fill", step: 0, endDate: nil, done: false, failed: false))
    }

    func replyFinished(text: String, failed: Bool) {
        guard let activity = reply else { return }
        let plain = ArtifactParser.stripArtifacts(text).replacingOccurrences(of: "\n", with: " ")
        let preview = plain.count > 140 ? String(plain.prefix(140)) + "…" : plain
        end(activity, .init(title: failed ? tr("ตอบไม่สำเร็จ") : tr("Clay ตอบเสร็จแล้ว"),
                            detail: preview.isEmpty ? tr("แตะเพื่อเปิด Clay") : preview,
                            symbol: "checkmark.bubble.fill", step: 0, endDate: nil, done: !failed, failed: failed),
            after: 30 * 60)
        reply = nil
    }

    // MARK: App life cycle

    /// Leaving Clay: ask iOS for a little more time so a reply or browser task can finish.
    func appWentToBackground(streaming: Bool, browsing: Bool) {
        if streaming { replyContinuesInBackground() }
        guard streaming || browsing, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Clay work") { [weak self] in
            Task { @MainActor in self?.finishBackgroundTask() }
        }
    }

    func appBecameActive() {
        finishBackgroundTask()
        // Timers that are over: clear them.
        for (id, activity) in timers {
            if let end = activity.content.state.endDate, end <= Date() {
                self.end(activity, nil, after: 0)
                timers[id] = nil
            }
        }
        // A reply activity is only useful while you're away.
        if let r = reply, r.activityState == .active {
            end(r, nil, after: 0)
            reply = nil
        }
    }

    private func finishBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
