import SwiftUI
import ReplayKit
import Network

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

    // Socket from the broadcast extension (127.0.0.1:47119).
    private var listener: NWListener?
    private var client: NWConnection?
    private let socketQueue = DispatchQueue(label: "clay.screen.socket")
    @Published private(set) var extensionConnected = false

    private func startSocket() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredInterfaceType = .loopback   // only this phone can connect
        guard let l = try? NWListener(using: params, on: 47_119) else { return }
        l.newConnectionHandler = { [weak self] c in
            Task { @MainActor in self?.accept(c) }
        }
        l.start(queue: socketQueue)
        listener = l
    }

    private func stopSocket() {
        client?.cancel()
        client = nil
        listener?.cancel()
        listener = nil
        extensionConnected = false
    }

    private func accept(_ c: NWConnection) {
        client?.cancel()
        client = c
        c.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready: self?.extensionConnected = true
                case .failed, .cancelled: self?.extensionConnected = false
                default: break
                }
            }
        }
        c.start(queue: socketQueue)
        readFrame(c)
    }

    /// Frames arrive as a 4-byte big-endian length followed by the JPEG.
    private nonisolated func readFrame(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, done, error in
            guard let header, header.count == 4, error == nil else {
                if done || error != nil { Task { @MainActor in self?.extensionConnected = false } }
                return
            }
            let length = header.reduce(0) { ($0 << 8) | Int($1) }
            guard length > 0, length < 8_000_000 else { c.cancel(); return }
            c.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, done2, error2 in
                if let body, body.count == length {
                    Task { @MainActor in self?.deliver(body) }
                }
                if error2 == nil && !done2 { self?.readFrame(c) }
            }
        }
    }

    private func deliver(_ jpeg: Data) {
        lastFrameAt = Date()
        framesSent += 1
        onFrame?(jpeg)
        setSharing(true)
    }

    func startListening() {
        startSocket()
        guard timer == nil else { return }
        lastChange = UIPasteboard(name: Self.frameBoard, create: false)?.changeCount ?? -1
        let t = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stopListening() {
        stopSocket()
        timer?.invalidate()
        timer = nil
        setSharing(false)
        onFrame = nil
        onSharingChanged = nil
    }

    /// Ask the extension to end the broadcast (it checks about once a second).
    func requestStop() {
        client?.send(content: Data("S".utf8), completion: .contentProcessed { _ in })
        let now = String(Date().timeIntervalSince1970)
        UIPasteboard(name: Self.controlBoard, create: true)?.setData(Data(now.utf8), forPasteboardType: Self.stopType)
        setSharing(false)
    }

    private func poll() {
        if let pb = UIPasteboard(name: Self.frameBoard, create: false), pb.changeCount != lastChange {
            lastChange = pb.changeCount
            // Backup path: only used when the socket isn't delivering.
            if Date().timeIntervalSince(lastFrameAt) > 2,
               let jpeg = pb.data(forPasteboardType: Self.frameType), !jpeg.isEmpty {
                deliver(jpeg)
            }
        }
        setSharing(Date().timeIntervalSince(lastFrameAt) < 3.5 || extensionConnected)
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
