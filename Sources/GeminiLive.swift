import AVFoundation
import QuartzCore
import Foundation
import UIKit

/// Real-time voice (and camera) conversation with Gemini over the Live API (WebSocket).
/// Gemini hears your voice directly and talks back in its own voice, and you can interrupt it.
final class GeminiLiveSession: NSObject, ObservableObject {
    enum State: Equatable {
        case idle, connecting, ready, failed(String), ended
    }

    @Published var state: State = .idle
    @Published var userText = ""
    @Published var modelText = ""
    @Published var isModelSpeaking = false
    @Published var inputLevel: Float = 0
    @Published var outputLevel: Float = 0
    @Published var isMuted = false {
        didSet { muted = isMuted }
    }

    /// Live numbers for the troubleshooting panel (tap the top bar in voice mode).
    struct Debug: Equatable {
        var micFormat = "-"
        var chunksSent = 0
        var messagesIn = 0
        var audioChunksIn = 0
        var lastEvent = "-"
        var closeReason = ""
    }
    @Published var debug = Debug()
    /// False when echo cancellation isn't available (then tap the circle to interrupt).
    @Published var canBargeIn = true
    private var chunksSentAudioThread = 0

    /// Called on the main thread when a turn finishes: (what the user said, what Gemini said).
    var onTurn: ((String, String) -> Void)?

    /// Newest first. If a model isn't available on this key, the next one is tried.
    static let models = ["gemini-3.8-live", "gemini-2.5-flash-native-audio-preview-12-2025"]
    private var modelIndex = 0
    var modelName: String { Self.models[min(modelIndex, Self.models.count - 1)] }

    struct Voice: Identifiable {
        let id: String
        let detail: String
    }

    static let voices: [Voice] = [
        Voice(id: "Kore", detail: "Firm"), Voice(id: "Aoede", detail: "Breezy"),
        Voice(id: "Leda", detail: "Youthful"), Voice(id: "Zephyr", detail: "Bright"),
        Voice(id: "Puck", detail: "Upbeat"), Voice(id: "Charon", detail: "Informative"),
        Voice(id: "Fenrir", detail: "Excitable"), Voice(id: "Orus", detail: "Firm"),
    ]

    private var socket: URLSessionWebSocketTask?
    private lazy var urlSession = URLSession(configuration: .default)
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    /// No echo cancellation available: mute the mic while Gemini talks so it doesn't hear itself.
    private var halfDuplex = false
    private var modelSpeakingFlag = false          // read on the audio thread
    private var micGateUntil: CFTimeInterval = 0   // read on the audio thread
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var audioRunning = false

    private var apiKey = ""
    private var systemText = ""
    /// Offer Google Search and Clay's phone actions to Gemini (retried without them if the model refuses).
    private var wantsTools = false
    private var toolsThisAttempt = false
    /// Runs one phone action Gemini asked for and returns what to tell it.
    var onToolCall: ((String, [String: Any]) async -> [String: Any])?
    private var voice = "Kore"
    private var setupDone = false
    private var closedByUser = false
    private var muted = false             // read on the audio thread

    private var pendingBuffers = 0        // main thread
    private var playbackGeneration = 0    // main thread
    private var turnUser = ""
    private var turnModel = ""
    private var turnFinished = false

    // MARK: Public

    func connect(apiKey: String, system: String, voice: String, tools: Bool = false) {
        self.apiKey = apiKey
        self.systemText = system
        self.voice = voice
        wantsTools = tools
        toolsThisAttempt = tools
        modelIndex = 0
        closedByUser = false
        debug = Debug()
        chunksSentAudioThread = 0
        openSocket()
    }

    func disconnect() {
        closedByUser = true
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
        stopAudio()
        commitTurn()
        if state != .idle { state = .ended }
    }

    /// Sends one camera frame (JPEG). Gemini looks at about one frame a second.
    func sendFrame(_ jpeg: Data) {
        guard state == .ready else { return }
        sendJSON(["realtimeInput": ["video": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]]])
    }

    // MARK: Socket

    private func openSocket() {
        state = .connecting
        setupDone = false
        var comps = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
        comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = comps.url else {
            state = .failed(tr("เชื่อมต่อไม่ได้"))
            return
        }
        let task = urlSession.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        socket = task
        task.resume()

        var setupBody: [String: Any] = [
                "model": "models/\(modelName)",
                "generationConfig": [
                    "responseModalities": ["AUDIO"],
                    "speechConfig": [
                        "voiceConfig": ["prebuiltVoiceConfig": ["voiceName": voice]],
                    ],
                ] as [String: Any],
                "systemInstruction": ["parts": [["text": systemText]]],
                "inputAudioTranscription": [String: Any](),
                "outputAudioTranscription": [String: Any](),
        ]
        if toolsThisAttempt {
            let search: [String: Any] = ["googleSearch": [String: Any]()]
            let functions: [String: Any] = ["functionDeclarations": [Self.actionFunction]]
            setupBody["tools"] = [search, functions]
        }
        sendJSON(["setup": setupBody])
        receive(on: task)
    }

    private func sendJSON(_ object: [String: Any]) {
        guard let task = socket,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                var data: Data?
                switch message {
                case .data(let d): data = d
                case .string(let s): data = s.data(using: .utf8)
                @unknown default: break
                }
                if let data = data,
                   let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    DispatchQueue.main.async { self.handle(json) }
                }
                self.receive(on: task)
            case .failure(let error):
                let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                DispatchQueue.main.async {
                    guard task === self.socket, !self.closedByUser else { return }
                    self.socketClosed(reason: reason.isEmpty ? error.localizedDescription : reason)
                }
            }
        }
    }

    private func socketClosed(reason: String) {
        // The setup was refused: first try the same model without tools, then the next model.
        if !setupDone && toolsThisAttempt {
            toolsThisAttempt = false
            socket?.cancel()
            openSocket()
            return
        }
        if !setupDone && modelIndex + 1 < Self.models.count {
            modelIndex += 1
            toolsThisAttempt = wantsTools
            socket?.cancel()
            openSocket()
            return
        }
        stopAudio()
        commitTurn()
        socket = nil
        debug.closeReason = reason
        state = setupDone ? .ended : .failed(reason)
    }

    private func handle(_ json: [String: Any]) {
        debug.messagesIn += 1
        debug.lastEvent = json.keys.sorted().joined(separator: ",")
        if json["setupComplete"] != nil {
            setupDone = true
            state = .ready
            requestMicThenStart()
            return
        }
        if let toolCall = json["toolCall"] as? [String: Any],
           let calls = toolCall["functionCalls"] as? [[String: Any]] {
            handleToolCalls(calls)
            return
        }
        guard let content = json["serverContent"] as? [String: Any] else { return }
        debug.lastEvent = "serverContent: " + content.keys.sorted().joined(separator: ",")

        if let input = content["inputTranscription"] as? [String: Any], let text = input["text"] as? String, !text.isEmpty {
            if turnFinished {
                // A new turn has begun: clear what was on screen.
                turnFinished = false
                userText = ""
                modelText = ""
            }
            turnUser += text
            userText = turnUser.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let output = content["outputTranscription"] as? [String: Any], let text = output["text"] as? String, !text.isEmpty {
            turnFinished = false
            turnModel += text
            modelText = turnModel.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let turn = content["modelTurn"] as? [String: Any], let parts = turn["parts"] as? [[String: Any]] {
            for part in parts {
                if let inline = part["inlineData"] as? [String: Any],
                   let b64 = inline["data"] as? String,
                   let audio = Data(base64Encoded: b64) {
                    debug.audioChunksIn += 1
                    play(audio)
                }
            }
        }
        if (content["interrupted"] as? Bool) == true {
            stopPlayback()
            if !turnModel.isEmpty { turnModel += "…" }
            commitTurn()
        }
        if (content["turnComplete"] as? Bool) == true {
            commitTurn()
        }
    }

    // MARK: Tools

    @Published var toolActivity: String?

    private func handleToolCalls(_ calls: [[String: Any]]) {
        Task { @MainActor in
            var responses: [[String: Any]] = []
            for call in calls {
                let id = call["id"] as? String ?? ""
                let name = call["name"] as? String ?? ""
                let args = call["args"] as? [String: Any] ?? [:]
                self.toolActivity = (args["type"] as? String) ?? name
                let response = await self.onToolCall?(name, args) ?? ["error": "Not available"]
                responses.append(["id": id, "name": name, "response": response])
            }
            self.toolActivity = nil
            self.sendJSON(["toolResponse": ["functionResponses": responses]])
        }
    }

    static let actionTypes = ["calendar.read", "calendar.create", "reminder.read", "reminder.create", "contacts.find",
                              "alarm", "timer", "maps", "open", "call", "message", "shortcut", "chats.search"]

    /// One function covering all of Clay's phone actions (same names and fields as the chat agent).
    static var actionFunction: [String: Any] {
        let fields = ["title", "start", "end", "location", "alert", "due", "time", "label", "minutes", "seconds",
                      "destination", "origin", "mode", "navigate", "query", "app", "url", "to", "subject", "name",
                      "from", "text"]
        var properties: [String: Any] = [
            "type": ["type": "STRING", "enum": actionTypes, "description": "Which action to run."] as [String: Any],
        ]
        for f in fields {
            properties[f] = ["type": "STRING"]
        }
        properties["text"] = ["type": "STRING", "description": "Notes, message text, or a shortcut's input."]
        return [
            "name": "clay_action",
            "description": "Do something on the user's iPhone: read or add calendar events and reminders, find a contact, set an alarm or timer, open maps or directions, open an app, call, draft a message, run a Shortcut, or search the user's past Clay chats. Dates are local time as YYYY-MM-DDTHH:mm.",
            "parameters": [
                "type": "OBJECT",
                "properties": properties,
                "required": ["type"],
            ] as [String: Any],
        ]
    }

    private func commitTurn() {
        let user = turnUser.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = turnModel.trimmingCharacters(in: .whitespacesAndNewlines)
        turnUser = ""
        turnModel = ""
        turnFinished = true
        guard !user.isEmpty || !model.isEmpty else { return }
        onTurn?(user, model)
    }

    // MARK: Audio

    private func requestMicThenStart() {
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if granted {
                    self.startAudio()
                } else {
                    self.state = .failed(tr("ยังไม่ได้อนุญาตไมโครโฟน เปิดได้ที่ ตั้งค่า → Clay"))
                }
            }
        }
    }

    private func startAudio() {
        startAudio(echoCancellation: true)
    }

    /// Starts mic + speaker. First with iOS echo cancellation (so you can talk over Gemini);
    /// if the mic delivers nothing that way, starts again without it.
    private func startAudio(echoCancellation: Bool) {
        guard !audioRunning, socket != nil else { return }
        halfDuplex = !echoCancellation
        canBargeIn = echoCancellation
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord,
                                    mode: echoCancellation ? .voiceChat : .default,
                                    options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)

            engine = AVAudioEngine()
            player = AVAudioPlayerNode()
            let input = engine.inputNode
            if echoCancellation {
                try? input.setVoiceProcessingEnabled(true)
            }

            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: playFormat)

            let inFormat = input.outputFormat(forBus: 0)
            debug.micFormat = "\(Int(inFormat.sampleRate)) Hz · \(inFormat.channelCount) ch · " + (echoCancellation ? "AEC" : "half-duplex")
            guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
                state = .failed(tr("เปิดไมโครโฟนไม่ได้ ลองใหม่อีกครั้ง"))
                return
            }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
                self?.process(buffer)
            }
            engine.prepare()
            try engine.start()
            player.play()
            audioRunning = true
        } catch {
            if echoCancellation {
                tearDownEngine()
                startAudio(echoCancellation: false)
            } else {
                state = .failed(error.localizedDescription)
            }
            return
        }

        // Watchdog: no mic audio after a moment → try the other way.
        let before = chunksSentAudioThread
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, self.audioRunning, self.chunksSentAudioThread == before else { return }
            if echoCancellation {
                self.tearDownEngine()
                self.startAudio(echoCancellation: false)
            } else if self.chunksSentAudioThread == 0 {
                self.state = .failed(tr("เปิดไมโครโฟนไม่ได้ ลองใหม่อีกครั้ง"))
                self.stopAudio()
            }
        }
    }

    private func tearDownEngine() {
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        if halfDuplex == false { try? engine.inputNode.setVoiceProcessingEnabled(false) }
        audioRunning = false
    }

    private func stopAudio() {
        guard audioRunning else { return }
        audioRunning = false
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        engine.stop()
        pendingBuffers = 0
        playbackGeneration += 1
        isModelSpeaking = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Mic audio → 16 kHz 16-bit mono PCM → Gemini.
    private func process(_ buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        guard frames > 1, rate > 0 else { return }
        if muted || (halfDuplex && (modelSpeakingFlag || CACurrentMediaTime() < micGateUntil)) {
            DispatchQueue.main.async { self.inputLevel = 0 }
            return
        }

        // Read the first channel as floats, whatever the mic's format is.
        let stride = max(1, buffer.stride)
        var mono = [Float](repeating: 0, count: frames)
        if let f = buffer.floatChannelData {
            for i in 0..<frames { mono[i] = f[0][i * stride] }
        } else if let p = buffer.int16ChannelData {
            for i in 0..<frames { mono[i] = Float(p[0][i * stride]) / 32768 }
        } else if let p = buffer.int32ChannelData {
            for i in 0..<frames { mono[i] = Float(p[0][i * stride]) / 2147483648 }
        } else {
            return
        }

        // Resample to 16 kHz (linear) and convert to 16-bit.
        let step = rate / 16000
        var samples: [Int16] = []
        samples.reserveCapacity(Int(Double(frames) / step) + 2)
        var pos = 0.0
        var sum: Float = 0
        while pos < Double(frames - 1) {
            let i = Int(pos)
            let t = Float(pos - Double(i))
            let v = max(-1, min(1, mono[i] * (1 - t) + mono[i + 1] * t))
            sum += v * v
            samples.append(Int16(v * 32767))
            pos += step
        }
        guard !samples.isEmpty else { return }
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }

        let level = min(1, sqrt(sum / Float(samples.count)) * 6)
        chunksSentAudioThread += 1
        let sent = chunksSentAudioThread
        DispatchQueue.main.async {
            self.inputLevel = level
            self.debug.chunksSent = sent
        }

        sendJSON(["realtimeInput": ["audio": ["mimeType": "audio/pcm;rate=16000", "data": data.base64EncodedString()]]])
    }

    /// Gemini's audio: 24 kHz 16-bit mono PCM.
    private func play(_ data: Data) {
        guard audioRunning else { return }
        let count = data.count / 2
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(count)),
              let dst = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        var sum: Float = 0
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                let v = Float(sample) / 32768
                dst[i] = v
                sum += v * v
            }
        }
        outputLevel = min(1, sqrt(sum / Float(count)) * 5)

        pendingBuffers += 1
        isModelSpeaking = true
        modelSpeakingFlag = true
        let generation = playbackGeneration
        player.scheduleBuffer(buffer) { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, generation == self.playbackGeneration else { return }
                self.pendingBuffers = max(0, self.pendingBuffers - 1)
                if self.pendingBuffers == 0 {
                    self.isModelSpeaking = false
                    self.modelSpeakingFlag = false
                    self.micGateUntil = CACurrentMediaTime() + 0.4
                    self.outputLevel = 0
                }
            }
        }
        if !player.isPlaying { player.play() }
    }

    /// Stop Gemini talking (tap the circle). Useful when the mic is muted while it speaks.
    func interruptPlayback() {
        stopPlayback()
    }

    /// You started talking over Gemini: drop what it was about to say.
    private func stopPlayback() {
        modelSpeakingFlag = false
        micGateUntil = 0
        playbackGeneration += 1
        pendingBuffers = 0
        player.stop()
        if audioRunning { player.play() }
        isModelSpeaking = false
        outputLevel = 0
    }
}
