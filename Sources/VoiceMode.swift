import SwiftUI
import UIKit

/// Hands-free conversation: listen → send when you pause → read the reply aloud → listen again.
struct VoiceModeView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    var onSend: (String, Data?) -> Void

    private enum Phase { case starting, listening, thinking, speaking, paused }

    @StateObject private var speech = SpeechRecognizer()
    @StateObject private var camera = CameraFeed()
    @State private var speechLanguage = SpeechLanguage.current
    @ObservedObject private var speaker = Speaker.shared
    @State private var phase: Phase = .starting
    @State private var silenceTask: Task<Void, Never>?
    @State private var awaitingReply = false
    @State private var pulse = false
    @State private var lastHeard = ""
    @AppStorage("voiceBargeIn") private var bargeIn = true

    private var statusText: String {
        switch phase {
        case .starting: return tr("กำลังเริ่ม…")
        case .listening: return speech.transcript.isEmpty ? tr("พูดได้เลย ฉันกำลังฟัง") : tr("กำลังฟัง…")
        case .thinking: return tr("กำลังคิด…")
        case .speaking: return bargeIn ? tr("พูดแทรกได้เลย หรือแตะวงกลม") : tr("แตะวงกลมเพื่อขัดจังหวะ")
        case .paused: return tr("หยุดชั่วคราว")
        }
    }

    private var lastReply: String {
        guard let m = store.current?.messages.last, m.role == .assistant, !m.isError else { return "" }
        return ArtifactParser.stripArtifacts(m.text)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            if camera.isOn {
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .transition(.opacity)
                LinearGradient(colors: [.black.opacity(0.45), .clear, .black.opacity(0.65)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 24) {
                HStack(spacing: 10) {
                    Text(settings.currentModel.name)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(camera.isOn ? Color.white.opacity(0.85) : Theme.textSecondary)
                    Spacer()
                    languagePill
                    CircleButton(icon: "xmark") { close() }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Spacer()

                orb
                    .scaleEffect(camera.isOn ? 0.5 : 1)
                    .animation(Theme.spring, value: camera.isOn)
                    .onTapGesture { tapOrb() }

                Text(statusText)
                    .font(.headline)
                    .foregroundStyle(camera.isOn ? Color.white : Theme.textPrimary)
                    .animation(Theme.quick, value: statusText)

                ScrollView {
                    Text(phase == .listening ? speech.transcript : (phase == .speaking ? lastReply : lastHeard))
                        .font(.system(size: 20, weight: .regular, design: .serif))
                        .foregroundStyle(camera.isOn ? Color.white.opacity(phase == .listening ? 1 : 0.8)
                                         : (phase == .listening ? Theme.textPrimary : Theme.textSecondary))
                        .shadow(color: camera.isOn ? .black.opacity(0.5) : .clear, radius: 4)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 32)
                }
                .frame(maxHeight: 180)

                if let error = speech.errorMessage ?? camera.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Spacer()

                HStack(spacing: 22) {
                    Button {
                        toggleCamera()
                    } label: {
                        Image(systemName: camera.isOn ? "video.fill" : "video")
                            .font(.system(size: 20))
                            .foregroundStyle(camera.isOn ? Color.black : Theme.textPrimary)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(camera.isOn ? Color.white : Theme.composer))
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel(camera.isOn ? tr("ปิดกล้อง") : tr("เปิดกล้อง"))

                    if camera.isOn {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            camera.flip()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                                .font(.system(size: 20))
                                .foregroundStyle(Color.white)
                                .frame(width: 64, height: 64)
                                .background(Circle().fill(Color.white.opacity(0.22)))
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(tr("กลับกล้อง"))
                        .transition(.scale.combined(with: .opacity))
                    }

                    Button {
                        togglePause()
                    } label: {
                        Image(systemName: phase == .paused ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(phase == .paused ? Color.white : Theme.textPrimary)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(phase == .paused ? Color.red.opacity(0.85) : Theme.composer))
                    }
                    .buttonStyle(.pressable)

                    Button {
                        close()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .frame(width: 64, height: 64)
                            .background(Circle().fill(Color.red))
                    }
                    .buttonStyle(.pressable)
                }
                .animation(Theme.spring, value: camera.isOn)
                .padding(.bottom, 30)
            }
        }
        .onAppear {
            pulse = true
            SoundFX.shared.play(.voiceOn)
            UIApplication.shared.isIdleTimerDisabled = true
            startListening()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            stopAll()
            SoundFX.shared.play(.voiceOff)
            camera.stop()
        }
        .onChange(of: speech.transcript) {
            if phase == .speaking { checkBargeIn() } else { scheduleSilenceCheck() }
        }
        .onChange(of: speech.isRecording) {
            // Recognition can end on its own (long silence, errors).
            guard !speech.isRecording, phase == .listening else { return }
            if !speech.transcript.trimmingCharacters(in: .whitespaces).isEmpty {
                finishUtterance()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    if phase == .listening && !speech.isRecording { speech.start(localeIdentifier: locale) }
                }
            }
        }
        .onChange(of: store.isStreaming) {
            if !store.isStreaming && awaitingReply {
                awaitingReply = false
                speakLastReply()
            }
        }
        .onChange(of: speaker.speakingID) {
            if speaker.speakingID == nil && phase == .speaking {
                if speech.isRecording {
                    // Finished on its own: restart so leftover echo isn't sent.
                    speech.stop()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { startListening() }
                } else {
                    startListening()
                }
            }
        }
    }

    // MARK: Orb

    @ViewBuilder
    private var orb: some View {
        if FX.enabled {
            ZStack {
                LiquidOrb(level: phase == .speaking ? 0.45 : (phase == .listening ? CGFloat(speech.level) : 0.08),
                          color: Theme.accent, active: phase != .paused, diameter: 190)
                Image(systemName: icon)
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .shadow(color: .black.opacity(0.2), radius: 6)
            }
            .animation(.easeOut(duration: 0.15), value: speech.level)
        } else {
            legacyOrb
        }
    }

    private var legacyOrb: some View {
        let speed: Double = phase == .speaking ? 0.45 : (phase == .thinking ? 0.7 : 1.3)
        return ZStack {
            Circle()
                .fill(Theme.accent.opacity(0.18))
                .frame(width: 230, height: 230)
                .scaleEffect(pulse && phase != .paused ? 1.08 : 0.92)
            Circle()
                .fill(RadialGradient(colors: [Theme.accent, Theme.accent.opacity(0.65)],
                                     center: .topLeading, startRadius: 10, endRadius: 180))
                .frame(width: 170, height: 170)
                .scaleEffect(pulse && phase != .paused ? 1.0 : 0.94)
                .shadow(color: Theme.accent.opacity(0.35), radius: 24)
            Image(systemName: icon)
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.variableColor.iterative, isActive: phase == .listening || phase == .speaking)
        }
        .opacity(phase == .paused ? 0.5 : 1)
        .animation(.easeInOut(duration: speed).repeatForever(autoreverses: true), value: pulse)
        .animation(Theme.spring, value: phase)
    }

    private var icon: String {
        switch phase {
        case .starting, .listening: return "waveform"
        case .thinking: return "ellipsis"
        case .speaking: return "speaker.wave.2.fill"
        case .paused: return "pause.fill"
        }
    }

    // MARK: Flow

    private var locale: String { speechLanguage.rawValue }

    private var languagePill: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            speechLanguage = speechLanguage == .th ? .en : .th
            SpeechLanguage.current = speechLanguage
            // Restart the mic in the new language.
            if phase == .listening {
                silenceTask?.cancel()
                speech.stop()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { startListening() }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 12, weight: .semibold))
                Text(speechLanguage.short)
                    .font(.footnote.weight(.semibold))
            }
            .foregroundStyle(camera.isOn ? Color.white : Theme.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Capsule().fill(camera.isOn ? Color.white.opacity(0.22) : Theme.composer))
        }
        .buttonStyle(.pressable)
    }

    private func toggleCamera() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(Theme.spring) {
            if camera.isOn { camera.stop() } else { camera.start() }
        }
    }

    private func startListening() {
        silenceTask?.cancel()
        phase = .listening
        speech.start(localeIdentifier: locale)
    }

    private func scheduleSilenceCheck() {
        guard phase == .listening else { return }
        silenceTask?.cancel()
        let snapshot = speech.transcript
        guard !snapshot.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        silenceTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled && phase == .listening && speech.transcript == snapshot {
                finishUtterance()
            }
        }
    }

    private func finishUtterance() {
        silenceTask?.cancel()
        let text = speech.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        phase = .thinking
        speech.stop()
        guard !text.isEmpty else {
            startListening()
            return
        }
        lastHeard = text
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        awaitingReply = true
        onSend(text, camera.snapshot())
        // If sending didn't start (e.g. already busy), go back to listening.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if awaitingReply && !store.isStreaming && phase == .thinking {
                awaitingReply = false
                speakLastReply()
            }
        }
    }

    private func speakLastReply() {
        guard let m = store.current?.messages.last, m.role == .assistant, !m.isError, !m.text.isEmpty else {
            startListening()
            return
        }
        phase = .speaking
        speaker.keepMicOpen = bargeIn
        speech.duplex = bargeIn
        if speaker.speakingID == m.id { speaker.stop() }
        speaker.toggle(id: m.id, text: m.text)
        if bargeIn {
            // Listen underneath the reply so the user can just start talking.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                if phase == .speaking && !speech.isRecording { speech.start(localeIdentifier: locale) }
            }
        }
    }

    /// The user spoke over the reply: stop talking and keep listening.
    private func checkBargeIn() {
        let heard = Self.normalize(speech.transcript)
        guard heard.count >= 4 else { return }
        // Ignore the phone hearing its own voice.
        if Self.normalize(lastReply).contains(heard) { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        phase = .listening
        speaker.stop()
        scheduleSilenceCheck()
    }

    private static func normalize(_ s: String) -> String {
        s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    private func tapOrb() {
        switch phase {
        case .speaking:
            speaker.stop()          // onChange(speakingID) starts listening again
        case .listening:
            if !speech.transcript.isEmpty { finishUtterance() }
        case .paused:
            startListening()
        default:
            break
        }
    }

    private func togglePause() {
        if phase == .paused {
            startListening()
        } else {
            silenceTask?.cancel()
            phase = .paused
            speech.stop()
            speaker.stop()
        }
    }

    private func stopAll() {
        silenceTask?.cancel()
        phase = .paused
        speech.stop()
        speaker.stop()
        speaker.keepMicOpen = false
        speech.duplex = false
    }

    private func close() {
        stopAll()
        dismiss()
    }
}

// MARK: - Launcher

/// Opens Gemini Live when it's turned on and a Gemini key is set, otherwise the classic voice mode.
struct VoiceLauncher: View {
    @EnvironmentObject private var settings: AppSettings
    var onSend: (String, Data?) -> Void
    @State private var useClassic = false

    var body: some View {
        if settings.liveVoice && !settings.geminiKey.isEmpty && !useClassic {
            LiveVoiceView(onUseClassic: { useClassic = true })
        } else {
            VoiceModeView(onSend: onSend)
        }
    }
}

// MARK: - Gemini Live

struct LiveVoiceView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    var onUseClassic: () -> Void

    @StateObject private var live = GeminiLiveSession()
    @StateObject private var camera = CameraFeed()
    @ObservedObject private var screen = ScreenShareReceiver.shared
    @AppStorage("screenShareWarned") private var screenShareWarned = false
    @State private var showShareWarning = false
    @State private var pickerTrigger = 0
    @State private var breathe = false
    @State private var showDebug = false
    private let frameTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var statusText: String {
        switch live.state {
        case .idle, .connecting: return tr("กำลังเชื่อมต่อ…")
        case .ready:
            if live.isMuted { return tr("ปิดไมค์อยู่") }
            if let activity = live.toolActivity { return trf("กำลังทำ: %@", AgentKind(rawValue: activity)?.title ?? activity) }
            if live.isModelSpeaking { return live.canBargeIn ? tr("พูดแทรกได้เลย") : tr("แตะวงกลมเพื่อขัดจังหวะ") }
            return tr("พูดได้เลย ฉันกำลังฟัง")
        case .failed: return tr("เชื่อมต่อไม่สำเร็จ")
        case .ended: return tr("จบการสนทนาแล้ว")
        }
    }

    private var caption: String {
        if !live.modelText.isEmpty { return live.modelText }
        return live.userText
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            if camera.isOn {
                CameraPreview(session: camera.session)
                    .ignoresSafeArea()
                    .transition(.opacity)
                LinearGradient(colors: [.black.opacity(0.45), .clear, .black.opacity(0.7)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            VStack(spacing: 22) {
                header
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                if showDebug { debugPanel.padding(.horizontal, 20) }

                Spacer()

                orb
                    .scaleEffect(camera.isOn ? 0.5 : 1)
                    .animation(Theme.spring, value: camera.isOn)
                    .onTapGesture {
                        if live.isModelSpeaking {
                            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                            live.interruptPlayback()
                        }
                    }

                Text(statusText)
                    .font(.headline)
                    .foregroundStyle(onCamera ? Color.white : Theme.textPrimary)
                    .animation(Theme.quick, value: statusText)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 10) {
                            if !live.userText.isEmpty && !live.modelText.isEmpty {
                                Text(live.userText)
                                    .font(.subheadline)
                                    .foregroundStyle(onCamera ? Color.white.opacity(0.7) : Theme.textSecondary)
                            }
                            Text(caption)
                                .font(.system(size: 20, weight: .regular, design: .serif))
                                .foregroundStyle(onCamera ? Color.white : Theme.textPrimary)
                                .id("caption")
                        }
                        .multilineTextAlignment(.center)
                        .shadow(color: onCamera ? .black.opacity(0.5) : .clear, radius: 4)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 32)
                    }
                    .frame(maxHeight: 190)
                    .onChange(of: caption) {
                        withAnimation { proxy.scrollTo("caption", anchor: .bottom) }
                    }
                }

                errorArea

                Spacer()

                controls
                    .padding(.bottom, 30)
            }
        }
        .onAppear {
            breathe = true
            SoundFX.shared.play(.voiceOn)
            UIApplication.shared.isIdleTimerDisabled = true
            connect()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if screen.isSharing { screen.requestStop() }
            screen.stopListening()
            live.disconnect()
            SoundFX.shared.play(.voiceOff)
            camera.stop()
        }
        .sheet(item: $store.composeRequest) { request in
            MessageComposeView(request: request)
                .ignoresSafeArea()
        }
        .onReceive(frameTimer) { _ in
            guard camera.isOn, !screen.isSharing, live.state == .ready,
                  let jpeg = camera.snapshot(maxDimension: 768) else { return }
            live.sendFrame(jpeg)
        }
        .background(BroadcastPicker(trigger: pickerTrigger).frame(width: 44, height: 44).allowsHitTesting(false))
        .overlay(alignment: .top) {
            if screen.isSharing {
                HStack(spacing: 8) {
                    Circle().fill(Color.red).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(tr("กำลังแชร์หน้าจอ · AI เห็นจอของคุณ"))
                            .font(.footnote.weight(.semibold))
                        Text(trf("ส่งภาพแล้ว %@ ภาพ", screen.framesSent))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Button {
                        screen.requestStop()
                    } label: {
                        Text(tr("หยุด"))
                            .font(.footnote.weight(.bold))
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(Color.red))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color.black.opacity(0.75)))
                .padding(.top, 54)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Theme.spring, value: screen.isSharing)
        .alert(tr("แชร์หน้าจอให้ AI ดู"), isPresented: $showShareWarning) {
            Button(tr("เริ่มแชร์")) {
                screenShareWarned = true
                pickerTrigger += 1
            }
            Button(tr("ยกเลิก"), role: .cancel) {}
        } message: {
            Text(tr("AI จะเห็นทุกอย่างบนจอ รวมถึงแจ้งเตือนที่เด้งขึ้นมา ระหว่างแชร์อย่าเปิดรหัสผ่านหรือแอปธนาคาร\n\nกด \"เริ่มถ่ายทอด\" ในหน้าต่างถัดไป แล้วสลับไปแอปไหนก็ได้ AI ดูได้อย่างเดียว กดแทนไม่ได้"))
        }
    }

    private var onCamera: Bool { camera.isOn }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(live.state == .ready ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text("Gemini Live · \(settings.liveVoiceName)")
                    .font(.footnote.weight(.medium))
                Image(systemName: showDebug ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(onCamera ? Color.white.opacity(0.9) : Theme.textSecondary)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(Theme.quick) { showDebug.toggle() } }
            Spacer()
            CircleButton(icon: "xmark") { close() }
        }
    }

    /// Troubleshooting numbers: is the mic sending, is Gemini answering?
    private var debugPanel: some View {
        let d = live.debug
        return VStack(alignment: .leading, spacing: 3) {
            Text("model: \(live.modelName)")
            Text("mic: \(d.micFormat) · level \(String(format: "%.2f", live.inputLevel))")
            Text("sent: \(d.chunksSent) · received: \(d.messagesIn) · audio: \(d.audioChunksIn)")
            Text("last: \(d.lastEvent)").lineLimit(2)
            if !d.closeReason.isEmpty { Text("closed: \(d.closeReason)").lineLimit(3) }
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(onCamera ? Color.white : Theme.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(onCamera ? Color.black.opacity(0.4) : Theme.composer))
        .textSelection(.enabled)
    }

    @ViewBuilder
    private var errorArea: some View {
        if case .failed(let reason) = live.state {
            VStack(spacing: 12) {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                HStack(spacing: 10) {
                    Button(tr("ลองใหม่")) { connect() }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    Button(tr("ใช้โหมดเสียงแบบเดิม")) {
                        live.disconnect()
                        onUseClassic()
                    }
                    .buttonStyle(.bordered)
                }
                .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 32)
        } else if live.state == .ended {
            Button(tr("เริ่มคุยใหม่")) { connect() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
        } else if let error = camera.errorMessage {
            Text(error)
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }

    @ViewBuilder
    private var orb: some View {
        if FX.enabled {
            let level = CGFloat(max(live.inputLevel, live.outputLevel))
            let active = live.state == .ready && !live.isMuted
            ZStack {
                LiquidOrb(level: level, color: Theme.accent, active: active || live.state == .connecting, diameter: 190)
                Image(systemName: icon)
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .shadow(color: .black.opacity(0.2), radius: 6)
            }
            .animation(.easeOut(duration: 0.12), value: level)
        } else {
            legacyOrb
        }
    }

    private var legacyOrb: some View {
        let level = CGFloat(max(live.inputLevel, live.outputLevel))
        let active = live.state == .ready && !live.isMuted
        return ZStack {
            Circle()
                .fill(Theme.accent.opacity(0.16))
                .frame(width: 240, height: 240)
                .scaleEffect((breathe && active ? 1.04 : 0.94) + level * 0.25)
            Circle()
                .fill(Theme.accent.opacity(0.28))
                .frame(width: 200, height: 200)
                .scaleEffect(1 + level * 0.18)
            Circle()
                .fill(RadialGradient(colors: [Theme.accent, Theme.accent.opacity(0.65)],
                                     center: .topLeading, startRadius: 10, endRadius: 180))
                .frame(width: 165, height: 165)
                .scaleEffect(1 + level * 0.08)
                .shadow(color: Theme.accent.opacity(0.35), radius: 24)
            Image(systemName: icon)
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
        }
        .opacity(active || live.state == .connecting ? 1 : 0.5)
        .animation(.easeOut(duration: 0.12), value: level)
        .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: breathe)
    }

    private var icon: String {
        switch live.state {
        case .idle, .connecting: return "ellipsis"
        case .ready:
            if live.isMuted { return "mic.slash.fill" }
            return live.isModelSpeaking ? "speaker.wave.2.fill" : "waveform"
        case .failed: return "exclamationmark"
        case .ended: return "phone.down.fill"
        }
    }

    private var controls: some View {
        HStack(spacing: 22) {
            roundButton(icon: camera.isOn ? "video.fill" : "video",
                        filled: camera.isOn,
                        label: camera.isOn ? tr("ปิดกล้อง") : tr("เปิดกล้อง")) {
                withAnimation(Theme.spring) {
                    if camera.isOn { camera.stop() } else { camera.start() }
                }
            }

            if camera.isOn {
                roundButton(icon: "arrow.triangle.2.circlepath.camera", filled: false, label: tr("กลับกล้อง")) {
                    camera.flip()
                }
                .transition(.scale.combined(with: .opacity))
            } else {
                roundButton(icon: screen.isSharing ? "rectangle.on.rectangle.slash" : "rectangle.on.rectangle",
                            filled: screen.isSharing,
                            label: screen.isSharing ? tr("หยุดแชร์หน้าจอ") : tr("แชร์หน้าจอ")) {
                    if screen.isSharing {
                        screen.requestStop()
                    } else if screenShareWarned {
                        pickerTrigger += 1
                    } else {
                        showShareWarning = true
                    }
                }
                .transition(.scale.combined(with: .opacity))
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                live.isMuted.toggle()
            } label: {
                Image(systemName: live.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(live.isMuted ? Color.white : (onCamera ? Color.white : Theme.textPrimary))
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(live.isMuted ? Color.red.opacity(0.85)
                                              : (onCamera ? Color.white.opacity(0.22) : Theme.composer)))
            }
            .buttonStyle(.pressable)

            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(Color.red))
            }
            .buttonStyle(.pressable)
        }
        .animation(Theme.spring, value: camera.isOn)
    }

    private func roundButton(icon: String, filled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(filled ? Color.black : (onCamera ? Color.white : Theme.textPrimary))
                .frame(width: 64, height: 64)
                .background(Circle().fill(filled ? Color.white : (onCamera ? Color.white.opacity(0.22) : Theme.composer)))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(label)
    }

    // MARK: Flow

    private func connect() {
        let session = live
        screen.onFrame = { jpeg in
            if session.state == .ready { session.sendFrame(jpeg) }
        }
        screen.onSharingChanged = { on in
            if on { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
        screen.startListening()
        live.onTurn = { user, model in
            store.appendVoiceTurn(user: user, assistant: model, modelName: "Gemini Live")
        }
        let tools = settings.agentEnabled
        live.onToolCall = { _, args in
            await runLiveAction(args)
        }
        Task { @MainActor in
            var extras = store.voiceExtras(settings: settings)
            if tools && settings.locationEnabled, let place = await LocationProvider.shared.context(allowPrompt: false) {
                extras += "\n\n" + place
            }
            if tools { extras += "\n\n" + Self.toolInstructions }
            extras += "\n\nThe user can share their iPhone screen with you during this call. When you receive images of a phone screen, that is what they are looking at right now: read it, explain it, and guide them step by step (say where to tap). You can only see the screen, not tap or type on it."
            let system = settings.liveSystemPrompt(extras: extras)
            live.connect(apiKey: settings.geminiKey, system: system, voice: settings.liveVoiceName, tools: tools)
        }
    }

    private static let toolInstructions = """
    You can act on the user's iPhone with the clay_action function: read or add calendar events (calendar.read from/to, calendar.create title/start/end/location), reminders (reminder.read, reminder.create title/due), find a contact (contacts.find name), set an alarm (alarm time="HH:mm" label) or a timer (timer minutes/seconds label), maps (maps destination/origin/mode, or query for places nearby), open an app (open app/query), call (call to), draft a message (message app=sms|line|email to text), run a Shortcut (shortcut name text), or search past chats (chats.search query). Use the current date and time above for relative dates. Say briefly what you're doing, then call the function, then tell the user the result in one short sentence. Opening another app (maps, calls, messages) leaves Clay and may end this call, so mention that before doing it. You can also use Google Search for current information.
    """

    /// Runs one phone action Gemini Live asked for and returns the result for it to speak.
    private func runLiveAction(_ args: [String: Any]) async -> [String: Any] {
        var attrs: [String: String] = [:]
        for (k, v) in args {
            if let s = v as? String { attrs[k] = s } else { attrs[k] = "\(v)" }
        }
        let type = attrs["type"] ?? ""
        let action = AgentAction(index: 0, type: type, attrs: attrs, body: attrs["text"] ?? "", isComplete: true)
        guard action.kind != .unknown, action.kind != .browser else {
            return ["status": "failed", "detail": "This action isn't available in a voice call."]
        }
        let outcome = await AgentExecutor.shared.run(action, settings: settings, allowOpen: true)
        var response: [String: Any] = [
            "status": outcome.result.status == .done ? "done" : (outcome.result.status == .ready ? "waiting" : "failed"),
            "detail": outcome.result.detail,
        ]
        if let report = outcome.report { response["data"] = report }
        if let compose = outcome.compose { store.composeRequest = compose }
        return response
    }

    private func close() {
        if screen.isSharing { screen.requestStop() }
        screen.stopListening()
        live.disconnect()
        camera.stop()
        dismiss()
    }
}
