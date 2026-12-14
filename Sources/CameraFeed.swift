import AVFoundation
import QuartzCore
import CoreImage
import SwiftUI
import UIKit

/// Live camera for voice mode. Shows a preview and hands out the latest frame as JPEG
/// so each spoken message can carry what the camera sees.
final class CameraFeed: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    @Published var isOn = false
    @Published var position: AVCaptureDevice.Position = .back
    @Published var errorMessage: String?

    private let queue = DispatchQueue(label: "clay.camera")
    private let output = AVCaptureVideoDataOutput()
    private let ciContext = CIContext()
    private var latest: CIImage?          // only touched on `queue`
    private var outputAdded = false
    private var lastGrab: CFTimeInterval = 0

    func start() {
        errorMessage = nil
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard granted else {
                    self.errorMessage = tr("ยังไม่ได้อนุญาตกล้อง เปิดได้ที่ ตั้งค่า → Clay")
                    return
                }
                let pos = self.position
                self.isOn = true
                self.queue.async {
                    self.configure(position: pos)
                    if !self.session.isRunning { self.session.startRunning() }
                }
            }
        }
    }

    func stop() {
        isOn = false
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.latest = nil
        }
    }

    func flip() {
        let newPosition: AVCaptureDevice.Position = position == .back ? .front : .back
        position = newPosition
        queue.async {
            self.latest = nil
            self.configure(position: newPosition)
        }
    }

    private func configure(position: AVCaptureDevice.Position) {
        session.beginConfiguration()
        // Leave the audio session alone so speech recognition keeps working.
        session.automaticallyConfiguresApplicationAudioSession = false
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }

        for input in session.inputs { session.removeInput(input) }
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
        }

        if !outputAdded {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) {
                session.addOutput(output)
                outputAdded = true
            }
        }
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90   // portrait
        }
        session.commitConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Keep about two frames a second; that's plenty for a snapshot and easy on the battery.
        let now = CACurrentMediaTime()
        guard now - lastGrab > 0.4, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastGrab = now
        // Copy out of the pixel buffer pool right away so we don't hold camera buffers.
        let image = CIImage(cvPixelBuffer: buffer)
        if let cg = ciContext.createCGImage(image, from: image.extent) {
            latest = CIImage(cgImage: cg)
        }
    }

    /// JPEG of what the camera sees right now, or nil if it's off.
    func snapshot(maxDimension: CGFloat = 1568) -> Data? {
        guard isOn else { return nil }
        var result: Data?
        queue.sync {
            guard let image = latest,
                  let cg = ciContext.createCGImage(image, from: image.extent) else { return }
            result = UIImage(cgImage: cg).resized(maxDimension: maxDimension).jpegData(compressionQuality: 0.75)
        }
        return result
    }
}

/// Full-bleed camera preview.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
