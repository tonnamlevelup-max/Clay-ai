import SwiftUI
import LocalAuthentication

// MARK: - Logo

struct MaliLogo: View {
    var size: CGFloat = 96

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(ClayMark.tileGradient)
            ClayMark(size: size, progress: 1)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.10), radius: size * 0.1, y: size * 0.04)
    }
}

/// The Clay mark: an open "C" shaped like a soft ring of clay, with a dot in its opening.
struct ClayMark: View {
    var size: CGFloat
    /// 0 = nothing drawn, 1 = full mark.
    var progress: CGFloat
    var dot: Bool = true

    static let cream = Color(UIColor(hex: 0xFAF6EE))
    static let tileGradient = LinearGradient(
        colors: [Color(UIColor(hex: 0xD27652)), Color(UIColor(hex: 0xB0502F))],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        let half = 0.39 * progress
        ZStack {
            Circle()
                .trim(from: 0.5 - half, to: 0.5 + half)
                .stroke(Self.cream, style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round))
                .frame(width: size * 0.5, height: size * 0.5)
            Circle()
                .fill(Self.cream)
                .frame(width: size * 0.13, height: size * 0.13)
                .offset(x: size * 0.25)
                .scaleEffect(dot ? 1 : 0.01, anchor: .center)
                .opacity(dot ? 1 : 0)
        }
    }
}

// MARK: - Biometrics

enum Biometrics {
    static var available: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static var label: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return tr("รหัสผ่านเครื่อง")
        }
    }

    static var icon: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return ctx.biometryType == .touchID ? "touchid" : "faceid"
    }

    static func authenticate(reason: String, completion: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(true) // No passcode set on device: don't lock the user out.
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
            DispatchQueue.main.async { completion(success) }
        }
    }
}

// MARK: - Lock screen

struct LockView: View {
    var onUnlock: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            MaliLogo(size: 84)
            Text(tr("Clay ถูกล็อกอยู่"))
                .font(.system(size: 24, weight: .regular, design: .serif))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Button(action: unlock) {
                Label(trf("ปลดล็อกด้วย %@", Biometrics.label), systemImage: Biometrics.icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(Theme.textPrimary)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .onAppear(perform: unlock)
    }

    private func unlock() {
        Biometrics.authenticate(reason: tr("ปลดล็อกเพื่อเปิดแชตของคุณ")) { ok in
            if ok { onUnlock() }
        }
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @EnvironmentObject private var settings: AppSettings

    private enum Step: Int { case welcome, name, connect, lock }

    @State private var step: Step = .welcome
    @State private var name = ""
    @State private var provider: Provider = .gemini
    @State private var key = ""
    @State private var checking = false
    @State private var errorText: String?
    @State private var lockEnabled = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if step != .welcome {
                progressBar
            }
            Group {
                switch step {
                case .welcome: welcome
                case .name: nameStep
                case .connect: connectStep
                case .lock: lockStep
                }
            }
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
        }
        .background(Theme.background.ignoresSafeArea())
        .onAppear {
            name = settings.userName
        }
    }

    private func go(_ next: Step) {
        focused = false
        errorText = nil
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { step = next }
    }

    private var progressBar: some View {
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { i in
                Capsule()
                    .fill(i <= step.rawValue ? Theme.accent : Theme.divider)
                    .frame(height: 4)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
    }

    // Step 0
    private var welcome: some View {
        VStack(spacing: 20) {
            Picker("Language / ภาษา", selection: $settings.language) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.label).tag(lang)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
            .padding(.top, 12)
            Spacer()
            MaliLogo(size: 104)
            Text("Clay")
                .font(.system(size: 44, weight: .regular, design: .serif))
                .foregroundStyle(Theme.textPrimary)
            Text(tr("ผู้ช่วย AI ส่วนตัวของคุณ\nคิด เขียน ค้นหา และสร้างไปด้วยกัน"))
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                feature("bubble.left.and.text.bubble.right", tr("คุยได้ทุกเรื่อง ภาษาไทยลื่นไหล"))
                feature("photo.on.rectangle.angled", tr("ส่งรูปและ PDF ให้ช่วยอ่าน"))
                feature("square.stack.3d.up", tr("สร้างหน้าเว็บ เกม และแผนภาพ"))
                feature("lock.shield", tr("แชตเก็บในเครื่องคุณเท่านั้น"))
            }
            .padding(.horizontal, 32)
            Spacer()
            primaryButton(tr("เริ่มต้นใช้งาน")) { go(.name) }
            Text(tr("สร้างโดย Claycover'Teams"))
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
                .padding(.top, -8)
                .padding(.bottom, 8)
        }
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.textPrimary)
        }
    }

    // Step 1
    private var nameStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("ให้เราเรียกคุณว่าอะไรดี?"))
                .font(.system(size: 30, weight: .regular, design: .serif))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 40)
            Text(tr("ใช้สำหรับทักทาย และให้ AI รู้จักคุณ"))
                .foregroundStyle(Theme.textSecondary)
            TextField(tr("ชื่อของคุณ"), text: $name)
                .font(.title3)
                .padding(16)
                .background(Theme.composer)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                .focused($focused)
                .submitLabel(.next)
                .onSubmit { saveName() }
            Spacer()
            primaryButton(name.trimmingCharacters(in: .whitespaces).isEmpty ? tr("ข้าม") : tr("ต่อไป")) { saveName() }
                .padding(.horizontal, -24)
        }
        .padding(.horizontal, 24)
        .onAppear { focused = true }
    }

    private func saveName() {
        settings.userName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        go(.connect)
    }

    // Step 2
    private var connectStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(tr("เชื่อมต่อ AI"))
                    .font(.system(size: 30, weight: .regular, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.top, 40)
                Text(tr("เลือกผู้ให้บริการแล้ววาง API key\nkey จะเก็บในเครื่องนี้อย่างปลอดภัย (Keychain)"))
                    .foregroundStyle(Theme.textSecondary)

                providerCard(.gemini, title: "Gemini", subtitle: tr("ของ Google · มีโควตาใช้ฟรี"), badge: tr("แนะนำเริ่มต้น"))
                providerCard(.groq, title: "Groq", subtitle: tr("ฟรี · เร็วมาก เก่งโค้ด"), badge: nil)
                providerCard(.anthropic, title: "Claude", subtitle: tr("ของ Anthropic · จ่ายตามการใช้งาน"), badge: nil)

                SecureField(keyPlaceholder, text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(16)
                    .background(Theme.composer)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                    .focused($focused)

                HStack {
                    Link(destination: keyURL) {
                        Label(tr("ยังไม่มี key? กดเพื่อสร้าง"), systemImage: "arrow.up.right.square")
                            .font(.footnote)
                    }
                    Spacer()
                    Button {
                        if let s = UIPasteboard.general.string { key = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    } label: {
                        Label(tr("วาง"), systemImage: "doc.on.clipboard")
                            .font(.footnote)
                    }
                }

                if let errorText = errorText {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(Theme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                primaryButton(checking ? tr("กำลังตรวจสอบ…") : tr("ตรวจสอบและเชื่อมต่อ"), loading: checking) { checkKey() }
                    .padding(.horizontal, -24)
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || checking)
                    .opacity(key.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)

                Button(tr("ข้ามไปก่อน ใส่ทีหลังได้ในตั้งค่า")) { go(.lock) }
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func providerCard(_ p: Provider, title: String, subtitle: String, badge: String?) -> some View {
        let locked = ModelOption.isProviderLocked(p)
        return Button {
            guard !locked else { return }
            provider = p
            errorText = nil
        } label: {
            HStack(spacing: 14) {
                Image(systemName: provider == p ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(provider == p ? Theme.accent : Theme.textSecondary)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(title).font(.headline).foregroundStyle(Theme.textPrimary)
                        if let badge = badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        }
                    }
                    Text(locked ? tr("ล็อกอยู่ · ยังใช้ไม่ได้") : subtitle).font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if locked {
                    Image(systemName: "lock.fill").foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(16)
            .background(Theme.composer)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(provider == p ? Theme.accent : Theme.composerBorder, lineWidth: provider == p ? 2 : 1))
            .opacity(locked ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(locked)
    }

    private var keyPlaceholder: String {
        switch provider {
        case .gemini: return tr("วาง Gemini API key (AIza…)")
        case .groq: return tr("วาง Groq API key (gsk_…)")
        case .anthropic: return tr("วาง Claude API key (sk-ant-…)")
        }
    }

    private var keyURL: URL {
        switch provider {
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")!
        case .groq: return URL(string: "https://console.groq.com/keys")!
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")!
        }
    }

    private func checkKey() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        focused = false
        checking = true
        errorText = nil
        let p = provider
        Task { @MainActor in
            do {
                try await AIService.validateKey(provider: p, key: k)
                switch p {
                case .anthropic:
                    settings.anthropicKey = k
                    settings.modelID = "claude-sonnet-5-5"
                case .gemini:
                    settings.geminiKey = k
                    settings.modelID = ModelOption.defaultID
                case .groq:
                    settings.groqKey = k
                    settings.modelID = ModelOption.defaultID
                }
                checking = false
                if settings.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                go(.lock)
            } catch {
                checking = false
                errorText = error.localizedDescription
                if settings.haptics { UINotificationFeedbackGenerator().notificationOccurred(.error) }
            }
        }
    }

    // Step 3
    private var lockStep: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: Biometrics.icon)
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(Theme.accent)
            Text(tr("ล็อกแชตของคุณ"))
                .font(.system(size: 30, weight: .regular, design: .serif))
                .foregroundStyle(Theme.textPrimary)
            Text(trf("ต้องสแกน %@ ทุกครั้งที่เปิดแอป\nกันคนอื่นแอบอ่านแชต", Biometrics.label))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            Toggle(trf("เปิดล็อกด้วย %@", Biometrics.label), isOn: $lockEnabled)
                .padding(16)
                .background(Theme.composer)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .disabled(!Biometrics.available)
                .onChange(of: lockEnabled) {
                    if lockEnabled {
                        Biometrics.authenticate(reason: tr("ยืนยันเพื่อเปิดการล็อกแอป")) { ok in
                            if !ok { lockEnabled = false }
                        }
                    }
                }
            Spacer()
            Spacer()
            primaryButton(tr("เริ่มแชตเลย")) {
                settings.appLockEnabled = lockEnabled
                withAnimation(.easeInOut(duration: 0.35)) {
                    settings.hasOnboarded = true
                }
            }
        }
    }

    private func primaryButton(_ title: String, loading: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if loading { ProgressView().tint(.white) }
                Text(title)
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.background)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Theme.textPrimary)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }
}
