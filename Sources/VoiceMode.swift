import SwiftUI
import UIKit

/// Hands-free conversation: listen → send when you pause → read the reply aloud → listen again.
struct VoiceModeView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    var onSend: (String) -> Void

    private enum Phase { case starting, listening, thinking, speaking, paused }

    @StateObject private var speech = SpeechRecognizer()
    @ObservedObject private var speaker = Speaker.shared
    @State private var phase: Phase = .starting
    @State private var silenceTask: Task<Void, Never>?
    @State private var awaitingReply = false
    @State private var pulse = false
    @State private var lastHeard = ""

    private var statusText: String {
        switch phase {
        case .starting: return "กำลังเริ่ม…"
        case .listening: return speech.transcript.isEmpty ? "พูดได้เลย ฉันกำลังฟัง" : "กำลังฟัง…"
        case .thinking: return "กำลังคิด…"
        case .speaking: return "แตะวงกลมเพื่อขัดจังหวะ"
        case .paused: return "หยุดชั่วคราว"
        }
    }

    private var lastReply: String {
        guard let m = store.current?.messages.last, m.role == .assistant, !m.isError else { return "" }
        return ArtifactParser.stripArtifacts(m.text)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 24) {
                HStack {
                    Text(settings.currentModel.name)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    CircleButton(icon: "xmark") { close() }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)

                Spacer()

                orb
                    .onTapGesture { tapOrb() }

                Text(statusText)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .animation(Theme.quick, value: statusText)

                ScrollView {
                    Text(phase == .listening ? speech.transcript : (phase == .speaking ? lastReply : lastHeard))
                        .font(.system(size: 20, weight: .regular, design: .serif))
                        .foregroundStyle(phase == .listening ? Theme.textPrimary : Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 32)
                }
                .frame(maxHeight: 180)

                if let error = speech.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }

                Spacer()

                HStack(spacing: 40) {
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
                .padding(.bottom, 30)
            }
        }
        .onAppear {
            pulse = true
            UIApplication.shared.isIdleTimerDisabled = true
            startListening()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            stopAll()
        }
        .onChange(of: speech.transcript) {
            scheduleSilenceCheck()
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
                startListening()
            }
        }
    }

    // MARK: Orb

    private var orb: some View {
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

    private var locale: String {
        Locale.current.language.languageCode?.identifier == "en" ? "en-US" : "th-TH"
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
        onSend(text)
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
        if speaker.speakingID == m.id { speaker.stop() }
        speaker.toggle(id: m.id, text: m.text)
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
    }

    private func close() {
        stopAll()
        dismiss()
    }
}
