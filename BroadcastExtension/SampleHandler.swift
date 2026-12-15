import ReplayKit
import CoreImage
import ImageIO
import UIKit
import Network

/// Screen sharing for Clay voice calls.
/// iOS gives this extension the screen; it keeps about one small JPEG per second in a named
/// pasteboard (shared with the Clay app because both are signed by the same team, so no App Group
/// is needed). The Clay app, still running thanks to the voice call, forwards it to Gemini Live.
@objc(SampleHandler)
final class SampleHandler: RPBroadcastSampleHandler {
    static let frameBoard = UIPasteboard.Name("app.mali.chat.screen")
    static let controlBoard = UIPasteboard.Name("app.mali.chat.screen-control")
    static let frameType = "app.mali.chat.screen-frame"
    static let stopType = "app.mali.chat.screen-stop"

    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var lastFrame: CFAbsoluteTime = 0
    private var started = Date()

    private var isThai: Bool { (Locale.preferredLanguages.first ?? "").hasPrefix("th") }

    // Main path: a socket to the Clay app on this phone (127.0.0.1). The pasteboard is a backup.
    static let port: NWEndpoint.Port = 47_119
    private let queue = DispatchQueue(label: "clay.broadcast.socket")
    private var connection: NWConnection?
    private var connected = false
    private var sending = false
    private var lastConnectTry: CFAbsoluteTime = 0
    private var everConnected = false

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        started = Date()
        connect()
    }

    override func broadcastFinished() {
        connection?.cancel()
        connection = nil
        UIPasteboard(name: Self.frameBoard, create: false)?.items = []
    }

    private func connect() {
        lastConnectTry = CFAbsoluteTimeGetCurrent()
        connection?.cancel()
        let c = NWConnection(host: "127.0.0.1", port: Self.port, using: .tcp)
        c.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.connected = true
                self.everConnected = true
                self.listenForStop(c)
            case .failed, .cancelled:
                self.connected = false
            case .waiting:
                self.connected = false
                c.cancel()
            default: break
            }
        }
        connection = c
        c.start(queue: queue)
    }

    /// Any byte from the app means "stop sharing".
    private func listenForStop(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16) { [weak self] data, _, done, _ in
            guard let self else { return }
            if let data, !data.isEmpty { self.finish(self.isThai ? "Clay หยุดแชร์หน้าจอแล้ว" : "Clay stopped sharing your screen"); return }
            if done { self.connected = false; return }
            self.listenForStop(c)
        }
    }

    private func finish(_ message: String) {
        finishBroadcastWithError(NSError(domain: "Clay", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
    }

    private func send(_ jpeg: Data) {
        guard connected, !sending, let c = connection else { return }
        sending = true
        var length = UInt32(jpeg.count).bigEndian
        var packet = Data(bytes: &length, count: 4)
        packet.append(jpeg)
        c.send(content: packet, completion: .contentProcessed { [weak self] error in
            self?.sending = false
            if error != nil { self?.connected = false }
        })
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastFrame >= 1.0 else { return }
        lastFrame = now

        if stopRequested() {
            finish(isThai ? "Clay หยุดแชร์หน้าจอแล้ว" : "Clay stopped sharing your screen")
            return
        }
        if !connected && now - lastConnectTry > 2 { connect() }
        // Nobody listening for a while: Clay isn't in a voice call.
        if !everConnected && Date().timeIntervalSince(started) > 8 {
            finish(isThai ? "เปิดสายคุยกับ Clay (Gemini Live) ก่อน แล้วค่อยแชร์หน้าจอ"
                          : "Start a Gemini Live call in Clay first, then share your screen")
            return
        }

        autoreleasepool {
            guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            var image = CIImage(cvPixelBuffer: pixels)
            if let raw = CMGetAttachment(sampleBuffer, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
               let orientation = CGImagePropertyOrientation(rawValue: raw.uint32Value) {
                image = image.oriented(orientation)
            }
            let extent = image.extent
            let longest = max(extent.width, extent.height)
            guard longest > 0 else { return }
            let scale = min(1, 768 / longest)
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let options: [CIImageRepresentationOption: Any] = [
                CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.5
            ]
            guard let jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: options) else { return }
            send(jpeg)
            UIPasteboard(name: Self.frameBoard, create: true)?.setData(jpeg, forPasteboardType: Self.frameType)
        }
    }

    /// The Clay app asks to stop by writing the time of the request.
    private func stopRequested() -> Bool {
        guard let data = UIPasteboard(name: Self.controlBoard, create: false)?.data(forPasteboardType: Self.stopType),
              let text = String(data: data, encoding: .utf8), let t = Double(text) else { return false }
        return Date(timeIntervalSince1970: t) > started
    }
}
