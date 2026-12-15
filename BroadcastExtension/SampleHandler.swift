import ReplayKit
import CoreImage
import ImageIO
import UIKit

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

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        started = Date()
    }

    override func broadcastFinished() {
        UIPasteboard(name: Self.frameBoard, create: false)?.items = []
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastFrame >= 1.0 else { return }
        lastFrame = now

        if stopRequested() {
            let message = isThai ? "Clay หยุดแชร์หน้าจอแล้ว" : "Clay stopped sharing your screen"
            finishBroadcastWithError(NSError(domain: "Clay", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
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
