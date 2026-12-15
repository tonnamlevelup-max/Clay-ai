import SwiftUI
import ReplayKit

/// Receives the screen frames the broadcast extension (BroadcastExtension/) leaves in a shared
/// pasteboard and hands them to the voice call. Runs on a plain timer so it keeps working while
/// the user is in another app (the call's audio keeps Clay alive).
@MainActor
final class ScreenShareReceiver: ObservableObject {
    static let shared = ScreenShareReceiver()

    static let extensionID = "app.mali.chat.broadcast"
    private static let frameBoard = UIPasteboard.Name("app.mali.chat.screen")
    private static let controlBoard = UIPasteboard.Name("app.mali.chat.screen-control")
    private static let frameType = "app.mali.chat.screen-frame"
    private static let stopType = "app.mali.chat.screen-stop"

    @Published private(set) var isSharing = false
    @Published private(set) var framesSent = 0
    var onFrame: ((Data) -> Void)?
    var onSharingChanged: ((Bool) -> Void)?

    private var timer: Timer?
    private var lastChange = -1
    private var lastFrameAt = Date.distantPast

    func startListening() {
        guard timer == nil else { return }
        lastChange = UIPasteboard(name: Self.frameBoard, create: false)?.changeCount ?? -1
        let t = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopListening() {
        timer?.invalidate()
        timer = nil
        setSharing(false)
        onFrame = nil
        onSharingChanged = nil
    }

    /// Ask the extension to end the broadcast (it checks about once a second).
    func requestStop() {
        let now = String(Date().timeIntervalSince1970)
        UIPasteboard(name: Self.controlBoard, create: true)?.setData(Data(now.utf8), forPasteboardType: Self.stopType)
        setSharing(false)
    }

    private func poll() {
        if let pb = UIPasteboard(name: Self.frameBoard, create: false), pb.changeCount != lastChange {
            lastChange = pb.changeCount
            if let jpeg = pb.data(forPasteboardType: Self.frameType), !jpeg.isEmpty {
                lastFrameAt = Date()
                framesSent += 1
                onFrame?(jpeg)
            }
        }
        setSharing(Date().timeIntervalSince(lastFrameAt) < 3.5)
    }

    private func setSharing(_ on: Bool) {
        guard on != isSharing else { return }
        isSharing = on
        onSharingChanged?(on)
    }
}

/// The system "Start Broadcast" sheet, opened from our own button.
struct BroadcastPicker: UIViewRepresentable {
    /// Increase to open the sheet.
    var trigger: Int

    final class Coordinator { var last = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        picker.preferredExtension = ScreenShareReceiver.extensionID
        picker.showsMicrophoneButton = false
        picker.alpha = 0.02
        return picker
    }

    func updateUIView(_ picker: RPSystemBroadcastPickerView, context: Context) {
        guard trigger != context.coordinator.last else { return }
        context.coordinator.last = trigger
        DispatchQueue.main.async {
            for case let button as UIButton in picker.subviews {
                button.sendActions(for: .allTouchEvents)
            }
        }
    }
}
