import AVFoundation
import UIKit

/// "Keep working in the background": while Clay still has work (a reply, a browser task, a Clay Code session)
/// and you leave the app, it plays silence so iOS doesn't suspend it. It stops as soon as the work is done.
/// Mixes with other audio, so your music keeps playing.
@MainActor
final class BackgroundKeeper {
    static let shared = BackgroundKeeper()

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "keepAliveEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepAliveEnabled") }
    }

    /// Set by the app: is anything still working?
    var isWorking: () -> Bool = { false }

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private(set) var isActive = false

    func appWentToBackground() {
        guard isWorking() else { return }
        // A little extra time always (allowed for every app).
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Clay keep alive") { [weak self] in
                Task { @MainActor in self?.endBackgroundTask() }
            }
        }
        guard Self.isEnabled, !isActive else { return }
        start()
    }

    func appBecameActive() {
        stop()
        endBackgroundTask()
    }

    private func start() {
        // A voice conversation is open (its screen keeps the display awake): leave its audio alone.
        if UIApplication.shared.isIdleTimerDisabled { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let p = try AVAudioPlayer(data: Self.silence)
            p.numberOfLoops = -1
            p.volume = 0
            p.prepareToPlay()
            p.play()
            player = p
            isActive = true
        } catch {
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if !self.isWorking() {
                    self.stop()
                    self.endBackgroundTask()
                }
            }
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        guard isActive else { return }
        player?.stop()
        player = nil
        isActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// One second of silent 16-bit mono PCM in a WAV container.
    private static let silence: Data = {
        let sampleRate: UInt32 = 8000
        let samples = sampleRate
        let dataSize = samples * 2
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataSize)
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }()
}
