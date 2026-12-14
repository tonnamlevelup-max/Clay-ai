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
    @ObservedObject private var google = GoogleAccount.shared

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

    // Step 0: sign in with Google (required)
    private var welcome: some View {
        SignInScreen { profile in
            if settings.userName.trimmingCharacters(in: .whitespaces).isEmpty {
                let first = profile.name.split(separator: " ").first.map(String.init) ?? profile.name
                settings.userName = first
                name = first
            }
            go(settings.userName.isEmpty ? .name : .connect)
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


/// The four-colour Google "G", drawn (no logo image needed).
struct GoogleGlyph: View {
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let line = size * 0.2
            let r = (size - line) / 2
            let center = CGPoint(x: size / 2, y: size / 2)
            ZStack {
                arc(center, r, from: -40, to: 45).stroke(Color(red: 0.26, green: 0.52, blue: 0.96), lineWidth: line)
                arc(center, r, from: 45, to: 135).stroke(Color(red: 0.20, green: 0.66, blue: 0.33), lineWidth: line)
                arc(center, r, from: 135, to: 200).stroke(Color(red: 0.98, green: 0.74, blue: 0.02), lineWidth: line)
                arc(center, r, from: 200, to: 320).stroke(Color(red: 0.92, green: 0.26, blue: 0.21), lineWidth: line)
                Rectangle()
                    .fill(Color(red: 0.26, green: 0.52, blue: 0.96))
                    .frame(width: size * 0.48, height: line)
                    .position(x: center.x + size * 0.24, y: center.y)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func arc(_ c: CGPoint, _ r: CGFloat, from: Double, to: Double) -> Path {
        Path { p in
            p.addArc(center: c, radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        }
    }
}


/// Original art for the sign-in screen: Clay's open "C" with clay-coloured pebbles orbiting it.
struct WelcomeArt: View {
    @State private var spin = false
    @State private var drawn = false

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let pebbles: [CGFloat] = [0.085, 0.06, 0.07, 0.045]
            ZStack {
                // Soft halo
                Circle()
                    .fill(Theme.accent.opacity(0.10))
                    .frame(width: size * 0.92, height: size * 0.92)
                    .scaleEffect(spin ? 1.04 : 0.96)

                // Orbit line
                Circle()
                    .stroke(Theme.textTertiary.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [3, 7]))
                    .frame(width: size * 0.78, height: size * 0.78)

                // The open "C"
                Circle()
                    .trim(from: 0.5 - (drawn ? 0.39 : 0), to: 0.5 + (drawn ? 0.39 : 0))
                    .stroke(Theme.textPrimary, style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round))
                    .frame(width: size * 0.42, height: size * 0.42)
                Circle()
                    .fill(Theme.accent)
                    .frame(width: size * 0.09, height: size * 0.09)
                    .offset(x: size * 0.21)
                    .scaleEffect(drawn ? 1 : 0.01)

                // Orbiting pebbles
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .fill(Theme.accent.opacity(i == 0 ? 1 : 0.85 - Double(i) * 0.15))
                        .frame(width: size * pebbles[i], height: size * pebbles[i])
                        .offset(x: size * 0.39)
                        .rotationEffect(.degrees(Double(i) * 92 + (spin ? 360 : 0)))
                }
            }
            .frame(width: size, height: size)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.0).delay(0.2)) { drawn = true }
            withAnimation(.linear(duration: 24).repeatForever(autoreverses: false)) { spin = true }
        }
    }
}


/// The sign-in screen (first launch, and whenever you're signed out). Signing in with Google is required.
struct SignInScreen: View {
    var onSignedIn: (GoogleAccount.Profile) -> Void
    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var google = GoogleAccount.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Menu {
                    Picker("Language / ภาษา", selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.label).tag(lang)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "globe")
                        Text(settings.language.label)
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Capsule().fill(Theme.composer))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            // Wordmark
            HStack(spacing: 10) {
                MaliLogo(size: 34)
                Text("Clay")
                    .font(.system(size: 34, weight: .regular, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
            }
            .padding(.top, 8)

            Spacer()
            WelcomeArt()
                .frame(width: 260, height: 260)
            Spacer()

            Text(tr("AI ที่ช่วยให้ทุกอย่างง่ายขึ้น"))
                .font(.system(size: 34, weight: .regular, design: .serif))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 24)
            Spacer()

            signInButtons

            Text(tr("สร้างโดย Claycover'Teams · แชตของคุณเก็บในเครื่องนี้เท่านั้น"))
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .padding(.bottom, 12)
        }
    }

    /// Like Claude's first screen: continue with Google (Apple is coming soon).
    private var signInButtons: some View {
        VStack(spacing: 12) {
            Button {
                Task { @MainActor in
                    await google.signIn()
                    if let p = google.profile, google.isSignedIn {
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        onSignedIn(p)
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    if google.isWorking {
                        ProgressView().tint(.black)
                    } else {
                        GoogleGlyph().frame(width: 22, height: 22)
                    }
                    Text("Continue with Google")
                }
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(Capsule().fill(Color.white))
                .overlay(Capsule().stroke(Color.black.opacity(0.08), lineWidth: 1))
            }
            .buttonStyle(.pressable)
            .disabled(google.isWorking)

            Button {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 20))
                    Text("Continue with Apple")
                    Text("Coming soon")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.accent.opacity(0.15)))
                }
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.45))
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(Capsule().fill(Color.white.opacity(0.75)))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Coming soon")

            if let e = google.lastError {
                Text(e)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
    }

}
