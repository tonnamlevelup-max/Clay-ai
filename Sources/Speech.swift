import Foundation
import AVFoundation
import Speech
import SwiftUI
import WebKit

// MARK: - Speech to text (voice input)

/// Which language the mic listens for. Separate from the app language so a Thai speaker can use
/// the app in English and still talk in Thai.
enum SpeechLanguage: String, CaseIterable, Identifiable {
    case th = "th-TH"
    case en = "en-US"

    var id: String { rawValue }
    var short: String { self == .th ? "ไทย" : "EN" }
    var label: String { self == .th ? "ไทย" : "English" }

    static var current: SpeechLanguage {
        get {
            if let raw = UserDefaults.standard.string(forKey: "speechLanguage"),
               let lang = SpeechLanguage(rawValue: raw) { return lang }
            // Default: Thai if the phone has Thai as a language or a Thai keyboard, or the app is in Thai.
            let thaiLanguage = Locale.preferredLanguages.contains { $0.hasPrefix("th") }
            let thaiKeyboard = UITextInputMode.activeInputModes.contains { ($0.primaryLanguage ?? "").hasPrefix("th") }
            return (thaiLanguage || thaiKeyboard || L10n.language == .th) ? .th : .en
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "speechLanguage") }
    }
}

final class SpeechRecognizer: ObservableObject {
    @Published var transcript = ""
    @Published var isRecording = false
    /// Microphone loudness 0…1 (for the voice orb).
    @Published var level: Double = 0
    @Published var errorMessage: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?

    func start(localeIdentifier: String = "th-TH") {
        guard !isRecording else { return }
        errorMessage = nil
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard status == .authorized else {
                    self.errorMessage = tr("ยังไม่ได้อนุญาตการรู้จำเสียง เปิดได้ที่ ตั้งค่า → Clay")
                    return
                }
                AVAudioApplication.requestRecordPermission { granted in
                    DispatchQueue.main.async {
                        if granted {
                            self.begin(localeIdentifier: localeIdentifier)
                        } else {
                            self.errorMessage = tr("ยังไม่ได้อนุญาตไมโครโฟน เปิดได้ที่ ตั้งค่า → Clay")
                        }
                    }
                }
            }
        }
    }

    /// Listen while the AI is talking (voice mode barge-in): echo-cancelled mic, speaker stays on.
    var duplex = false

    private func begin(localeIdentifier: String) {
        do {
            let session = AVAudioSession.sharedInstance()
            if duplex {
                try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth, .duckOthers])
            } else {
                try session.setCategory(.record, mode: .measurement, options: .duckOthers)
                if engine.inputNode.isVoiceProcessingEnabled { try? engine.inputNode.setVoiceProcessingEnabled(false) }
            }
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            if duplex { try? engine.inputNode.setVoiceProcessingEnabled(true) }

            let maybeRec = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)) ?? SFSpeechRecognizer()
            guard let rec = maybeRec, rec.isAvailable else {
                errorMessage = tr("ตอนนี้ใช้การรู้จำเสียงไม่ได้ ลองใหม่อีกครั้ง")
                return
            }
            recognizer = rec

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            request = req

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                req.append(buffer)
                guard let ch = buffer.floatChannelData?[0] else { return }
                let n = Int(buffer.frameLength)
                guard n > 0 else { return }
                var sum: Float = 0
                var i = 0
                while i < n { sum += ch[i] * ch[i]; i += 4 }
                let lvl = Double(min(1, sqrt(sum / Float(max(n / 4, 1))) * 9))
                DispatchQueue.main.async { self?.level = lvl }
            }
            engine.prepare()
            try engine.start()

            transcript = ""
            isRecording = true

            task = rec.recognitionTask(with: req) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self = self, self.isRecording else { return }
                    if let result = result {
                        self.transcript = result.bestTranscription.formattedString
                        if result.isFinal { self.stop() }
                    } else if error != nil {
                        self.stop()
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            stop()
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        isRecording = false
        if duplex { return }   // the speaker may still be using the session
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - Text to speech (read aloud)

final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()

    @Published var speakingID: UUID?
    /// Voice mode: keep the microphone usable while speaking so the user can interrupt.
    var keepMicOpen = false
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    func toggle(id: UUID, text: String) {
        if speakingID == id {
            synth.stopSpeaking(at: .immediate)
            speakingID = nil
            return
        }
        synth.stopSpeaking(at: .immediate)
        if keepMicOpen {
            try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat,
                                                             options: [.defaultToSpeaker, .allowBluetooth, .duckOthers])
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        }
        try? AVAudioSession.sharedInstance().setActive(true)

        let clean = Self.plainText(text)
        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = AVSpeechSynthesisVoice(language: Self.containsThai(clean) ? "th-TH" : "en-US")
        speakingID = id
        synth.speak(utterance)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        speakingID = nil
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.speakingID = nil }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            if !self.synth.isSpeaking { self.speakingID = nil }
        }
    }

    private static func containsThai(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0.value >= 0x0E00 && $0.value <= 0x0E7F }
    }

    /// Removes code blocks and Markdown symbols so the voice sounds natural.
    private static func plainText(_ s: String) -> String {
        var out: [String] = []
        var inCode = false
        for line in ArtifactParser.stripArtifacts(s).components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if inCode { continue }
            out.append(line)
        }
        var text = out.joined(separator: "\n")
        for symbol in ["**", "__", "`", "#", ">", "|", "* ", "- "] {
            text = text.replacingOccurrences(of: symbol, with: symbol.hasSuffix(" ") ? " " : "")
        }
        return text
    }
}

// MARK: - HTML / SVG preview (lightweight "artifacts")

struct WebPreview: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        uiView.loadHTMLString(html, baseURL: nil)
    }
}

struct PreviewSheet: View {
    let code: String
    let language: String
    @Environment(\.dismiss) private var dismiss

    private var document: String {
        let lang = language.lowercased()
        if lang == "svg" || (lang != "html" && code.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<svg")) {
            return """
            <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
            <style>html,body{margin:0;height:100%;display:flex;align-items:center;justify-content:center;background:#fff}svg{max-width:100%;height:auto}</style>
            </head><body>\(code)</body></html>
            """
        }
        if code.lowercased().contains("<html") || code.lowercased().contains("<!doctype") {
            return code
        }
        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"></head>
        <body>\(code)</body></html>
        """
    }

    var body: some View {
        NavigationStack {
            WebPreview(html: document)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(tr("พรีวิว"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(tr("ปิด")) { dismiss() }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: code) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                }
        }
    }
}
