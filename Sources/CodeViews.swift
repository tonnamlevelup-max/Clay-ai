import SwiftUI
import UIKit

// MARK: - Code tab home (sessions list + new session composer)

struct CodeHomeView: View {
    var openSidebar: () -> Void

    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var code = CodeStore.shared
    @ObservedObject private var github = GitHubAccount.shared

    @State private var prompt = ""
    @State private var repo: GitHubRepo?
    @State private var directToBase = false
    @State private var showConnect = false
    @State private var showRepoPicker = false
    @State private var showPlayground = false
    @State private var showArchived = false
    @State private var search = ""
    @State private var searching = false
    @State private var notice: String?
    @FocusState private var focused: Bool

    var body: some View {
        if let id = code.openID, code.session(id) != nil {
            CodeSessionView(id: id)
                .transition(.move(edge: .trailing))
        } else {
            home
        }
    }

    private var listed: [CodeSession] {
        let base = showArchived ? code.archivedSessions : code.visible
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { $0.title.lowercased().contains(q) || ($0.repo ?? "").lowercased().contains(q) }
    }

    private var home: some View {
        VStack(spacing: 0) {
            TabHeader(title: "Code", openSidebar: openSidebar) {
                HStack(spacing: 0) {
                    Button { withAnimation(Theme.quick) { searching.toggle(); if !searching { search = "" } } } label: {
                        Image(systemName: "magnifyingglass").frame(width: 40, height: 36)
                    }
                    Menu {
                        Button { showConnect = true } label: {
                            Label(github.isConnected ? "GitHub · @\(github.login)" : tr("เชื่อม GitHub"), systemImage: "link")
                        }
                        Button { withAnimation(Theme.quick) { showArchived.toggle() } } label: {
                            Label(showArchived ? tr("ดู session ล่าสุด") : tr("ดู session ที่เก็บแล้ว"), systemImage: "archivebox")
                        }
                        Button { showPlayground = true } label: {
                            Label(tr("สนามทดลองโค้ด"), systemImage: "play.rectangle")
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 40, height: 36)
                    }
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .background(Theme.composer, in: Capsule())
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if searching {
                        HStack {
                            Image(systemName: "magnifyingglass").foregroundStyle(Theme.textTertiary)
                            TextField(tr("ค้นหา session"), text: $search)
                                .textInputAutocapitalization(.never)
                        }
                        .padding(12)
                        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.bottom, 12)
                    }

                    sectionTitle("GitHub")
                    Button { showConnect = true } label: {
                        HStack(spacing: 14) {
                            Image(systemName: github.isConnected ? "checkmark.circle.fill" : "plus")
                                .font(.system(size: 20))
                                .foregroundStyle(github.isConnected ? Color.green : Theme.textSecondary)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(github.isConnected ? "@\(github.login)" : tr("เชื่อม GitHub"))
                                    .font(.system(size: 18))
                                    .foregroundStyle(Theme.textPrimary)
                                if github.isConnected {
                                    Text(trf("%@ repositories", github.repos.count)).font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable)

                    sectionTitle(showArchived ? tr("Session ที่เก็บแล้ว") : tr("Session ล่าสุด"))
                        .padding(.top, 18)

                    if listed.isEmpty {
                        emptyState
                    } else {
                        ForEach(listed) { s in sessionRow(s) }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 14)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)

            composer
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $showConnect) {
            GitHubConnectSheet().environmentObject(settings)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        .sheet(isPresented: $showRepoPicker) {
            RepoPickerSheet(selected: $repo).preferredColorScheme(settings.appearance.colorScheme)
        }
        .sheet(isPresented: $showPlayground) {
            CodePlaygroundView(openSidebar: nil, isSheet: true).environmentObject(settings)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        .task { if github.isConnected && github.repos.isEmpty { await github.loadRepos() } }
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 17)).foregroundStyle(Theme.textSecondary).padding(.bottom, 6)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: showArchived ? "archivebox" : "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 24))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 64, height: 64)
                .background(Theme.composer, in: Circle())
            Text(showArchived ? tr("ยังไม่มี session ที่เก็บไว้") : tr("ยังไม่มี session"))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(github.isConnected ? tr("เลือก repository แล้วสั่งงานได้เลย Clay จะอ่านโค้ด แก้ไข commit และ build ให้") : tr("เชื่อม GitHub เพื่อให้ Clay ทำงานกับโค้ดของคุณ หรือเริ่มแบบไม่มี repository ก็ได้"))
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func sessionRow(_ s: CodeSession) -> some View {
        Button {
            withAnimation(Theme.spring) { code.openID = s.id }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title).font(.system(size: 18)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(s.updated, style: .relative)
                        if let r = s.repo { Text("· " + r) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                }
                Spacer()
                statusDot(s)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button { code.archive(s.id, !s.archived) } label: {
                Label(s.archived ? tr("นำกลับมา") : tr("เก็บ"), systemImage: "archivebox")
            }
            Button(role: .destructive) { code.delete(s.id) } label: { Label(tr("ลบ"), systemImage: "trash") }
        }
    }

    @ViewBuilder
    private func statusDot(_ s: CodeSession) -> some View {
        if code.isRunning(s.id) {
            ProgressView().controlSize(.small)
        } else if s.status == "failed" {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
        } else if !s.pending.isEmpty {
            Image(systemName: "circle.dashed").foregroundStyle(Theme.accent)
        } else {
            Image(systemName: "circle").font(.system(size: 13)).foregroundStyle(Theme.textTertiary)
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if focused || !prompt.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip(icon: "arrow.triangle.branch", text: repo?.fullName ?? (github.isConnected ? tr("ไม่มี repository") : tr("เชื่อม GitHub"))) {
                            if github.isConnected { showRepoPicker = true } else { showConnect = true }
                        }
                        if let repo {
                            Menu {
                                Button { directToBase = false } label: {
                                    if directToBase { Text(tr("สร้าง branch ใหม่ + Pull Request")) }
                                    else { Label(tr("สร้าง branch ใหม่ + Pull Request"), systemImage: "checkmark") }
                                }
                                Button { directToBase = true } label: {
                                    if directToBase { Label(trf("Commit ลง %@ โดยตรง", repo.defaultBranch), systemImage: "checkmark") }
                                    else { Text(trf("Commit ลง %@ โดยตรง", repo.defaultBranch)) }
                                }
                            } label: {
                                chipLabel(icon: "point.topleft.down.to.point.bottomright.curvepath",
                                          text: directToBase ? repo.defaultBranch : tr("branch ใหม่"))
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            if let notice {
                Label(notice, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.composer, in: Capsule())
                    .frame(maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: 10) {
                TextField(tr("เริ่ม coding session"), text: $prompt, axis: .vertical)
                    .lineLimit(1...8)
                    .focused($focused)
                    .font(.system(size: 17))
                HStack(spacing: 10) {
                    Text(settings.currentModel.isAuto ? "Auto" : settings.currentModel.name)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.background.opacity(0.6), in: Capsule())
                    Spacer()
                    Button(action: start) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(prompt.trimmingCharacters(in: .whitespaces).isEmpty ? Theme.textTertiary : Color.black)
                            .frame(width: 38, height: 38)
                            .background(prompt.trimmingCharacters(in: .whitespaces).isEmpty ? Theme.background : Color.white, in: Circle())
                    }
                    .disabled(prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(14)
            .background(Theme.composer, in: RoundedRectangle(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .animation(Theme.quick, value: focused)
    }

    private func chipLabel(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text).lineLimit(1)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Theme.composer, in: Capsule())
        .overlay(Capsule().stroke(Theme.composerBorder, lineWidth: Theme.hairline))
    }

    private func chip(icon: String, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipLabel(icon: icon, text: text) }.buttonStyle(.pressable)
    }

    private func start() {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if settings.apiKey(for: .gemini).isEmpty && settings.apiKey(for: .groq).isEmpty {
            flash(tr("ใส่ API key ของ Gemini หรือ Groq ในตั้งค่าก่อน"))
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let id = code.create(prompt: text, repo: repo, directToBase: directToBase, settings: settings)
        prompt = ""
        focused = false
        withAnimation(Theme.spring) { code.openID = id }
    }

    private func flash(_ text: String) {
        withAnimation { notice = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation { notice = nil } }
    }
}

// MARK: - Session

struct CodeSessionView: View {
    let id: UUID

    @EnvironmentObject private var settings: AppSettings
    @ObservedObject private var code = CodeStore.shared
    @Environment(\.openURL) private var openURL
    @State private var input = ""
    @State private var expanded: Set<UUID> = []
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var diffPath: DiffTarget?
    @State private var showRepoPicker = false
    @State private var pickedRepo: GitHubRepo?
    @State private var confirmSwitch: GitHubRepo??
    @State private var confetti = 0
    @FocusState private var focused: Bool

    struct DiffTarget: Identifiable { let path: String; var id: String { path } }

    private var session: CodeSession? { code.session(id) }
    private var running: Bool { code.isRunning(id) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if let s = session {
                            if let repo = s.repo {
                                Label(repo + "  ·  " + s.branch, systemImage: "arrow.triangle.branch")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ForEach(s.steps) { step in stepView(step) }
                            if !s.pending.isEmpty && !running { pendingCard(s) }
                            if let r = s.review, !running { reviewCard(s, r) }
                            if let pr = s.prURL { linkCard(icon: "arrow.triangle.pull", title: "Pull Request", url: pr) }
                        }
                        if running { CogitatingView(text: code.phase[id] ?? "Cogitating…") }
                        Color.clear.frame(height: 8).id("bottom")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: session?.steps.count ?? 0) {
                    withAnimation(Theme.quick) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            composer
        }
        .background(Theme.background.ignoresSafeArea())
        .overlay { ConfettiBurst(trigger: confetti) }
        .onChange(of: session?.steps.last?.id) {
            guard let st = session?.steps.last, st.ok else { return }
            let celebrate = st.icon == "checkmark.seal" || (st.icon == "arrow.triangle.pull" && st.text == tr("เปิด Pull Request แล้ว"))
            if celebrate {
                confetti += 1
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
        .sheet(item: $diffPath) { t in
            DiffSheet(path: t.path,
                      old: session?.originals[t.path] ?? nil,
                      new: session?.pending[t.path] ?? nil,
                      unknownOriginal: session?.originals[t.path] == nil)
        }
        .sheet(isPresented: $showRepoPicker, onDismiss: {
            guard let s = session, pickedRepo?.fullName != s.repo else { return }
            if s.pending.isEmpty { code.switchRepo(id, to: pickedRepo) } else { confirmSwitch = .some(pickedRepo) }
        }) {
            RepoPickerSheet(selected: $pickedRepo)
        }
        .confirmationDialog(tr("ทิ้งการแก้ไขที่ยังไม่ได้ commit?"), isPresented: Binding(
            get: { confirmSwitch != nil }, set: { if !$0 { confirmSwitch = nil } }), titleVisibility: .visible) {
            Button(tr("ทิ้งแล้วเปลี่ยน repository"), role: .destructive) {
                if let r = confirmSwitch { code.switchRepo(id, to: r) }
                confirmSwitch = nil
            }
            Button(tr("ยกเลิก"), role: .cancel) { confirmSwitch = nil }
        }
        .alert(tr("เปลี่ยนชื่อ"), isPresented: $renaming) {
            TextField("", text: $newTitle)
            Button(tr("บันทึก")) { code.rename(id, newTitle) }
            Button(tr("ยกเลิก"), role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            CircleButton(icon: "chevron.left") { withAnimation(Theme.spring) { code.openID = nil } }
            Text(session?.title ?? "")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
            Spacer()
            Menu {
                if let url = session?.branchURL, let u = URL(string: url) {
                    Button { openURL(u) } label: { Label(tr("เปิดใน GitHub"), systemImage: "safari") }
                }
                if let pr = session?.prURL, let u = URL(string: pr) {
                    Button { openURL(u) } label: { Label("Pull Request", systemImage: "arrow.triangle.pull") }
                }
                if !running {
                    Button {
                        let current = session?.repo
                        pickedRepo = GitHubAccount.shared.repos.first { $0.fullName == current }
                        showRepoPicker = true
                    } label: { Label(tr("เปลี่ยน repository"), systemImage: "arrow.left.arrow.right") }
                }
                Button { newTitle = session?.title ?? ""; renaming = true } label: { Label(tr("เปลี่ยนชื่อ"), systemImage: "pencil") }
                Button { code.archive(id, !(session?.archived ?? false)) } label: {
                    Label(session?.archived == true ? tr("นำกลับมา") : tr("เก็บ"), systemImage: "archivebox")
                }
                Button(role: .destructive) { code.delete(id) } label: { Label(tr("ลบ"), systemImage: "trash") }
            } label: {
                HStack(spacing: 6) {
                    if running { ProgressView().controlSize(.small) }
                    Image(systemName: "ellipsis")
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .frame(height: 36)
                .padding(.horizontal, 14)
                .background(Theme.composer, in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func stepView(_ step: CodeStep) -> some View {
        switch step.kind {
        case .user:
            HStack {
                Spacer(minLength: 50)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(step.text)
                        .font(.body)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .background(Theme.userBubble, in: RoundedRectangle(cornerRadius: 20))
                        .textSelection(.enabled)
                    if step.detail == "queued" {
                        Text(tr("อยู่ในคิว")).font(.caption2).foregroundStyle(Theme.textTertiary)
                    }
                }
            }
        case .assistant:
            MarkdownView(text: step.text)
                .textSelection(.enabled)
        case .info:
            Text(step.text).font(.footnote).foregroundStyle(Theme.textTertiary).frame(maxWidth: .infinity)
        case .error:
            Label(step.text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.red)
        case .tool:
            toolRow(step)
        }
    }

    private func toolRow(_ step: CodeStep) -> some View {
        let isOpen = expanded.contains(step.id)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if !step.detail.isEmpty {
                    withAnimation(Theme.quick) {
                        if isOpen { expanded.remove(step.id) } else { expanded.insert(step.id) }
                    }
                } else if let link = step.link, let u = URL(string: link) {
                    openURL(u)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: step.icon.isEmpty ? "wrench.and.screwdriver" : step.icon)
                        .font(.system(size: 14))
                        .foregroundStyle(step.ok ? Theme.textSecondary : Color.red)
                        .frame(width: 20)
                    Text(step.text)
                        .font(.subheadline)
                        .foregroundStyle(step.ok ? Theme.textSecondary : Color.red)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if let link = step.link, let u = URL(string: link) {
                        Button { openURL(u) } label: {
                            Image(systemName: "arrow.up.right.square").foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    if !step.detail.isEmpty {
                        Image(systemName: isOpen ? "chevron.up" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(step.detail)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(maxHeight: 320)
                .background(Theme.codeBackground, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func pendingCard(_ s: CodeSession) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(trf("แก้ไขแล้ว %@ ไฟล์ ยังไม่ได้ commit", s.pending.count), systemImage: "doc.on.doc")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            ForEach(s.pending.keys.sorted(), id: \.self) { path in
                Button { diffPath = DiffTarget(path: path) } label: {
                    HStack(spacing: 8) {
                        Text(((s.pending[path] ?? nil) == nil ? "− " : "± ") + path)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Spacer(minLength: 4)
                        let st = DiffEngine.stats(old: s.originals[path] ?? nil, new: s.pending[path] ?? nil)
                        Text("+\(st.added)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.green)
                        Text("−\(st.removed)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.red)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if s.repo != nil {
                Button { code.commitPending(id) } label: {
                    Text(trf("Commit ไปที่ %@", s.branch))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 16))
    }

    private func reviewCard(_ s: CodeSession, _ r: CodeReviewDraft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "text.bubble").foregroundStyle(Theme.accent)
                Text(trf("ร่างรีวิว PR #%@", r.number))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(r.event == "APPROVE" ? "Approve" : (r.event == "REQUEST_CHANGES" ? "Request changes" : "Comment"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(r.event == "APPROVE" ? Color.green : (r.event == "REQUEST_CHANGES" ? Color.orange : Theme.textSecondary))
            }
            MarkdownView(text: r.body)
            Text(tr("รีวิวนี้ยังไม่ได้โพสต์ คนอื่นจะเห็นหลังจากคุณกดโพสต์"))
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
            HStack(spacing: 10) {
                Button { code.postReview(id) } label: {
                    Text(tr("โพสต์ไป GitHub"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.pressable)
                Button { UIPasteboard.general.string = r.body } label: {
                    Image(systemName: "doc.on.doc")
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(Theme.background, in: Circle())
                }
                .buttonStyle(.pressable)
                Button { code.discardReview(id) } label: {
                    Text(tr("ทิ้ง"))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 16))
    }

    private func linkCard(icon: String, title: String, url: String) -> some View {
        Button { if let u = URL(string: url) { openURL(u) } } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                    Text(url).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(Theme.textTertiary)
            }
            .padding(14)
            .background(Theme.composer, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.pressable)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(running ? tr("พิมพ์เข้าคิว…") : tr("ตอบกลับ…"), text: $input, axis: .vertical)
                .lineLimit(1...6)
                .focused($focused)
                .font(.system(size: 17))
                .padding(.vertical, 9)
            if !input.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.black)
                        .frame(width: 38, height: 38)
                        .background(Color.white, in: Circle())
                }
            } else if running {
                Button { code.stop(id) } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 38, height: 38)
                        .background(Theme.background, in: Circle())
                }
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 26))
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func send() {
        let t = input
        input = ""
        code.send(id, text: t, settings: settings)
    }
}

/// "Cogitating…" with a shimmer, like Claude Code.
struct CogitatingView: View {
    let text: String
    @State private var phase: CGFloat = -1

    var body: some View {
        HStack(spacing: 10) {
            DotsView()
            Text(text)
                .font(.system(size: 17))
                .foregroundStyle(Theme.accent)
                .overlay {
                    GeometryReader { geo in
                        LinearGradient(colors: [.clear, Color.white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: geo.size.width * 0.5)
                            .offset(x: phase * geo.size.width * 1.5)
                    }
                    .mask(Text(text).font(.system(size: 17)))
                }
                .lineLimit(1)
        }
        .padding(.vertical, 4)
        .onAppear {
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }
}

private struct DotsView: View {
    @State private var on = false
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(Theme.accent).frame(width: 5, height: 5)
                    .opacity(on ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.2), value: on)
            }
        }
        .onAppear { on = true }
    }
}

// MARK: - GitHub connect

struct GitHubConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject private var github = GitHubAccount.shared
    @State private var token = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if github.isConnected {
                    Section {
                        Label("@\(github.login)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(trf("%@ repositories", github.repos.count)).foregroundStyle(Theme.textSecondary)
                        Button(tr("โหลดรายชื่อ repository ใหม่")) { Task { await github.loadRepos() } }
                        Button(tr("ยกเลิกการเชื่อม GitHub"), role: .destructive) { github.disconnect() }
                    }
                }
                Section {
                    SecureField("github_pat_…", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        working = true
                        error = nil
                        Task {
                            do { try await github.connect(token: token); token = ""; dismiss() }
                            catch { self.error = error.localizedDescription }
                            working = false
                        }
                    } label: {
                        HStack {
                            Text(github.isConnected ? tr("เปลี่ยน token") : tr("เชื่อมต่อ"))
                            if working { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(token.trimmingCharacters(in: .whitespaces).isEmpty || working)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("Personal access token")
                } footer: {
                    Text(tr("token เก็บใน Keychain ของเครื่องนี้เท่านั้น"))
                }
                Section(tr("วิธีสร้าง token")) {
                    Text(tr("1. เปิด github.com → Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token\n2. Repository access: เลือก repo ที่จะให้ Clay ทำงาน\n3. Permissions → Repository: Contents, Pull requests, Actions, Workflows ตั้งเป็น Read and write (Metadata: Read)\n4. กด Generate แล้วคัดลอกมาวางที่นี่"))
                        .font(.footnote)
                    Button(tr("เปิดหน้าสร้าง token")) {
                        if let u = URL(string: "https://github.com/settings/personal-access-tokens/new") { openURL(u) }
                    }
                }
            }
            .navigationTitle("GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("เสร็จ")) { dismiss() } } }
        }
    }
}

// MARK: - Repo picker

struct RepoPickerSheet: View {
    @Binding var selected: GitHubRepo?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var github = GitHubAccount.shared
    @State private var search = ""

    private var filtered: [GitHubRepo] {
        let q = search.lowercased()
        return q.isEmpty ? github.repos : github.repos.filter { $0.fullName.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Button {
                    selected = nil
                    dismiss()
                } label: {
                    HStack {
                        Label(tr("ไม่มี repository"), systemImage: "nosign")
                        Spacer()
                        if selected == nil { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                }
                if github.loadingRepos && github.repos.isEmpty {
                    ProgressView()
                }
                ForEach(filtered) { repo in
                    Button {
                        selected = repo
                        dismiss()
                    } label: {
                        HStack {
                            Image(systemName: repo.isPrivate ? "lock" : "book.closed")
                                .foregroundStyle(Theme.textSecondary)
                            VStack(alignment: .leading) {
                                Text(repo.fullName).foregroundStyle(Theme.textPrimary)
                                Text(repo.defaultBranch).font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if selected?.fullName == repo.fullName { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                    }
                }
            }
            .searchable(text: $search)
            .refreshable { await github.loadRepos() }
            .navigationTitle(tr("เลือก repository"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("ปิด")) { dismiss() } } }
        }
        .task { if github.repos.isEmpty { await github.loadRepos() } }
    }
}


// MARK: - Diff

enum DiffEngine {
    enum Kind { case same, added, removed, gap }
    struct Line: Identifiable { let id: Int; let kind: Kind; let text: String; let oldNo: Int?; let newNo: Int? }

    static func lines(_ s: String?) -> [String] {
        guard let s, !s.isEmpty else { return [] }
        return s.components(separatedBy: "\n")
    }

    static func stats(old: String?, new: String?) -> (added: Int, removed: Int) {
        let a = lines(old), b = lines(new)
        if a.count + b.count > 20_000 { return (b.count, a.count) }
        let d = b.difference(from: a)
        return (d.insertions.count, d.removals.count)
    }

    /// Unified diff with 3 lines of context around each change.
    static func unified(old: String?, new: String?) -> [Line] {
        let a = lines(old), b = lines(new)
        var removed = Set<Int>(), inserted = Set<Int>()
        if a.count + b.count <= 20_000 {
            for change in b.difference(from: a) {
                switch change {
                case .remove(let o, _, _): removed.insert(o)
                case .insert(let o, _, _): inserted.insert(o)
                }
            }
        } else {
            removed = Set(a.indices); inserted = Set(b.indices)
        }
        var all: [(Kind, String, Int?, Int?)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count && removed.contains(i) { all.append((.removed, a[i], i + 1, nil)); i += 1 }
            else if j < b.count && inserted.contains(j) { all.append((.added, b[j], nil, j + 1)); j += 1 }
            else if i < a.count && j < b.count { all.append((.same, b[j], i + 1, j + 1)); i += 1; j += 1 }
            else if i < a.count { all.append((.removed, a[i], i + 1, nil)); i += 1 }
            else { all.append((.added, b[j], nil, j + 1)); j += 1 }
        }
        // Keep changes plus 3 lines of context; fold the rest.
        var keep = [Bool](repeating: false, count: all.count)
        for (k, l) in all.enumerated() where l.0 != .same {
            for x in max(0, k - 3)...min(all.count - 1, k + 3) { keep[x] = true }
        }
        var out: [Line] = []
        var hidden = 0
        for (k, l) in all.enumerated() {
            if keep[k] {
                if hidden > 0 { out.append(Line(id: out.count, kind: .gap, text: trf("⋯ %@ บรรทัดที่ไม่เปลี่ยน", hidden), oldNo: nil, newNo: nil)); hidden = 0 }
                out.append(Line(id: out.count, kind: l.0, text: l.1, oldNo: l.2, newNo: l.3))
            } else {
                hidden += 1
            }
            if out.count > 4_000 { break }
        }
        if hidden > 0 { out.append(Line(id: out.count, kind: .gap, text: trf("⋯ %@ บรรทัดที่ไม่เปลี่ยน", hidden), oldNo: nil, newNo: nil)) }
        return out
    }
}

struct DiffSheet: View {
    let path: String
    let old: String?
    let new: String?
    var unknownOriginal = false
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [DiffEngine.Line] = []
    @State private var stats = (added: 0, removed: 0)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if unknownOriginal && new != nil {
                        Text(tr("ไม่มีต้นฉบับของไฟล์นี้ในเครื่อง จึงแสดงเป็นไฟล์ใหม่ทั้งหมด"))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(12)
                    }
                    if new == nil {
                        Label(tr("ไฟล์นี้จะถูกลบ"), systemImage: "trash")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(12)
                    }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in row(line) }
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle((path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("ปิด")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 6) {
                        Text("+\(stats.added)").foregroundStyle(.green)
                        Text("−\(stats.removed)").foregroundStyle(.red)
                    }
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                }
            }
        }
        .task {
            let o = old, n = new
            let result = await Task.detached { (DiffEngine.unified(old: o, new: n), DiffEngine.stats(old: o, new: n)) }.value
            lines = result.0
            stats = result.1
        }
    }

    @ViewBuilder
    private func row(_ line: DiffEngine.Line) -> some View {
        switch line.kind {
        case .gap:
            Text(line.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.composer.opacity(0.6))
        default:
            HStack(alignment: .top, spacing: 6) {
                Text(line.newNo.map(String.init) ?? line.oldNo.map(String.init) ?? "")
                    .frame(width: 34, alignment: .trailing)
                    .foregroundStyle(Theme.textTertiary)
                Text(line.kind == .added ? "+" : (line.kind == .removed ? "−" : " "))
                    .foregroundStyle(line.kind == .added ? Color.green : (line.kind == .removed ? Color.red : Theme.textTertiary))
                Text(line.text.isEmpty ? " " : line.text)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5, design: .monospaced))
            .padding(.horizontal, 8).padding(.vertical, 1.5)
            .background(line.kind == .added ? Color.green.opacity(0.14) : (line.kind == .removed ? Color.red.opacity(0.14) : Color.clear))
        }
    }
}
