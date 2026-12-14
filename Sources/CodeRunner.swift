import SwiftUI
import UIKit
import WebKit

// MARK: - Model

enum CodeLanguage: String, CaseIterable, Codable, Identifiable {
    case python, javascript, html

    var id: String { rawValue }
    var label: String {
        switch self {
        case .python: return "Python"
        case .javascript: return "JavaScript"
        case .html: return "HTML"
        }
    }
    var icon: String {
        switch self {
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .javascript: return "curlybraces"
        case .html: return "globe"
        }
    }

    /// From a code-block tag like ```py or ```js.
    init?(tag: String) {
        switch tag.lowercased() {
        case "python", "py", "python3": self = .python
        case "javascript", "js", "node", "jsx": self = .javascript
        case "html", "htm", "xml", "svg": self = .html
        default: return nil
        }
    }
}

struct CodeRunResult {
    var output: String
    var error: String?
    var images: [UIImage] = []
    var duration: TimeInterval = 0

    /// Text for the AI.
    var report: String {
        var s = ""
        if !output.isEmpty { s += "Output:\n" + (output.count > 6000 ? String(output.prefix(6000)) + "\n…(truncated)" : output) }
        if let e = error { s += (s.isEmpty ? "" : "\n") + "Error:\n" + e }
        if !images.isEmpty { s += (s.isEmpty ? "" : "\n") + "[\(images.count) chart image(s) were shown to the user]" }
        return s.isEmpty ? "(no output)" : s
    }
}

// MARK: - Runner

/// Runs JavaScript and Python (Pyodide, WebAssembly) in a hidden web view, on the phone.
@MainActor
final class CodeRunner: NSObject, ObservableObject {
    static let shared = CodeRunner()

    @Published private(set) var isRunning = false
    @Published private(set) var status = ""
    @Published private(set) var pythonReady = false

    private var webView: WKWebView
    private var pageReady = false

    static let pyodideVersion = "0.27.7"
    static let timeout: TimeInterval = 60

    private override init() {
        webView = Self.makeWebView()
        super.init()
    }

    private static func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 400), configuration: config)
        return view
    }

    private static let harness = """
    <!doctype html><html><head><meta charset="utf-8"></head><body>
    <script>
    window.__fmt = function (v) {
      if (typeof v === 'string') return v;
      if (v === undefined) return 'undefined';
      if (v instanceof Error) return v.stack || String(v);
      try { return JSON.stringify(v, null, 2); } catch (e) { return String(v); }
    };
    window.__py = null;
    window.__loadPython = async function () {
      if (window.__py) return true;
      if (!window.loadPyodide) {
        await new Promise(function (resolve, reject) {
          const s = document.createElement('script');
          s.src = 'https://cdn.jsdelivr.net/pyodide/v\(CodeRunner.pyodideVersion)/full/pyodide.js';
          s.onload = resolve; s.onerror = function () { reject(new Error('Could not download Python (check your internet)')); };
          document.head.appendChild(s);
        });
      }
      window.__py = await loadPyodide();
      return true;
    };
    </script></body></html>
    """

    private func ensurePage() async {
        if pageReady { return }
        webView.loadHTMLString(Self.harness, baseURL: URL(string: "https://clay.local/"))
        for _ in 0..<50 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if !webView.isLoading { break }
        }
        pageReady = true
    }

    /// Throws away the web view (after a timeout, an endless loop can't be stopped any other way).
    func reset() {
        webView.stopLoading()
        webView = Self.makeWebView()
        pageReady = false
        pythonReady = false
        isRunning = false
        status = ""
    }

    func run(_ code: String, language: CodeLanguage) async -> CodeRunResult {
        guard language != .html else {
            return CodeRunResult(output: "HTML is shown as a preview, not run.", error: nil)
        }
        if isRunning { return CodeRunResult(output: "", error: tr("กำลังรันโค้ดอื่นอยู่")) }
        isRunning = true
        defer { isRunning = false; status = "" }
        await ensurePage()
        let start = Date()

        if language == .python && !pythonReady {
            status = tr("กำลังโหลด Python (ครั้งแรกใช้เวลาสักครู่)…")
            let loaded = await evaluate("await window.__loadPython(); return {ok: true};", arguments: [:], timeout: 120)
            if let error = loaded.error {
                return CodeRunResult(output: "", error: error)
            }
            pythonReady = true
        }
        status = tr("กำลังรัน…")

        let body: String
        switch language {
        case .javascript:
            body = """
            const logs = [];
            const push = (kind) => (...args) => logs.push((kind ? kind + ' ' : '') + args.map(window.__fmt).join(' '));
            const saved = {log: console.log, info: console.info, warn: console.warn, error: console.error};
            console.log = push(''); console.info = push(''); console.warn = push('⚠️'); console.error = push('❌');
            try {
              const AsyncFunction = Object.getPrototypeOf(async function(){}).constructor;
              let fn;
              try { fn = new AsyncFunction('return (' + code + '\\n)'); } catch (e) { fn = new AsyncFunction(code); }
              const value = await fn();
              if (value !== undefined) logs.push('→ ' + window.__fmt(value));
              return {output: logs.join('\\n')};
            } catch (e) {
              return {output: logs.join('\\n'), error: (e && e.stack) ? String(e) + '\\n' + e.stack.split('\\n').slice(0, 3).join('\\n') : String(e)};
            } finally {
              Object.assign(console, saved);
            }
            """
        case .python:
            body = """
            const py = window.__py;
            const out = [];
            py.setStdout({batched: (s) => out.push(s)});
            py.setStderr({batched: (s) => out.push(s)});
            try {
              await py.loadPackagesFromImports(code);
              if (code.includes('matplotlib')) {
                await py.runPythonAsync("import matplotlib\\nmatplotlib.use('Agg')");
              }
              const value = await py.runPythonAsync(code);
              if (value !== undefined && value !== null) {
                out.push('→ ' + String(value));
                if (value.destroy) value.destroy();
              }
              let images = [];
              if (code.includes('matplotlib')) {
                const pics = await py.runPythonAsync(`
            import io, base64
            _clay = []
            try:
                import matplotlib.pyplot as _plt
                for _n in _plt.get_fignums():
                    _b = io.BytesIO()
                    _plt.figure(_n).savefig(_b, format='png', dpi=110, bbox_inches='tight')
                    _clay.append(base64.b64encode(_b.getvalue()).decode())
                _plt.close('all')
            except Exception:
                pass
            ','.join(_clay)
            `);
                images = pics ? String(pics).split(',').filter(Boolean) : [];
              }
              return {output: out.join('\\n'), images: images};
            } catch (e) {
              return {output: out.join('\\n'), error: String(e && e.message ? e.message : e)};
            }
            """
        case .html:
            body = "return {}"
        }

        let raw = await evaluate(body, arguments: ["code": code], timeout: Self.timeout)
        var result = CodeRunResult(output: raw.output, error: raw.error, duration: Date().timeIntervalSince(start))
        result.images = raw.images.compactMap { Data(base64Encoded: $0).flatMap(UIImage.init(data:)) }
        return result
    }

    private struct Raw {
        var output = ""
        var error: String?
        var images: [String] = []
        var timedOut = false
    }

    private func evaluate(_ body: String, arguments: [String: Any], timeout: TimeInterval) async -> Raw {
        let view = webView
        let work = Task { @MainActor () -> Raw in
            do {
                let value = try await view.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: .page)
                let dict = value as? [String: Any] ?? [:]
                return Raw(output: dict["output"] as? String ?? "",
                           error: dict["error"] as? String,
                           images: dict["images"] as? [String] ?? [])
            } catch {
                return Raw(error: error.localizedDescription)
            }
        }
        let timer = Task { @MainActor () -> Raw? in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            return Task.isCancelled ? nil : Raw(error: trf("หมดเวลา (%@ วินาที) โค้ดอาจวนไม่จบ", Int(timeout)), timedOut: true)
        }
        // Whichever finishes first.
        let result: Raw = await withTaskGroup(of: Raw?.self) { group in
            group.addTask { await work.value }
            group.addTask { await timer.value }
            var first: Raw?
            for await r in group {
                if let r = r { first = r; break }
            }
            group.cancelAll()
            return first ?? Raw(error: "Cancelled")
        }
        timer.cancel()
        if result.timedOut { reset() }
        return result
    }
}

// MARK: - Snippets

struct CodeSnippet: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var language: CodeLanguage
    var code: String
    var updatedAt = Date()
}

@MainActor
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()
    @Published var snippets: [CodeSnippet] = [] { didSet { save() } }
    private let key = "codeSnippets.v1"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([CodeSnippet].self, from: data) {
            snippets = saved
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(snippets) { UserDefaults.standard.set(data, forKey: key) }
    }

    func upsert(_ s: CodeSnippet) {
        var s = s
        s.updatedAt = Date()
        if let i = snippets.firstIndex(where: { $0.id == s.id }) { snippets[i] = s } else { snippets.insert(s, at: 0) }
    }
}

// MARK: - Playground

/// The Code tab: write or ask AI for code, run it on the phone, see output and charts.
struct CodePlaygroundView: View {
    var openSidebar: (() -> Void)?
    var initialCode: String? = nil
    var initialLanguage: CodeLanguage? = nil
    var isSheet = false

    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var runner = CodeRunner.shared
    @ObservedObject private var snippets = SnippetStore.shared

    @State private var snippet = CodeSnippet(title: "", language: .python, code: CodePlaygroundView.sample(.python))
    @State private var result: CodeRunResult?
    @State private var showSnippets = false
    @State private var showPreview = false
    @State private var askText = ""
    @State private var asking = false
    @State private var askError: String?
    @FocusState private var editorFocused: Bool

    static func sample(_ lang: CodeLanguage) -> String {
        switch lang {
        case .python:
            return "# Python on your iPhone 🐍\nimport math\n\nfor n in range(1, 6):\n    print(n, math.factorial(n))\n"
        case .javascript:
            return "// JavaScript\nconst words = ['Clay', 'runs', 'code'];\nconsole.log(words.join(' '));\nwords.map(w => w.length)\n"
        case .html:
            return "<!doctype html>\n<html>\n<body style=\"font-family: -apple-system; padding: 24px\">\n  <h1>Hello from Clay</h1>\n  <button onclick=\"this.textContent = 'Clicked!'\">Tap me</button>\n</body>\n</html>\n"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isSheet {
                HStack {
                    Text("Code").font(.headline)
                    Spacer()
                    Button(tr("ปิด")) { dismiss() }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            } else if let openSidebar = openSidebar {
                TabHeader(title: "Code", openSidebar: openSidebar) {
                    Button { showSnippets = true } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 40, height: 40)
                    }
                }
            }

            toolbar
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

            editor

            askBar
                .padding(.horizontal, 16)
                .padding(.top, 8)

            if let r = result {
                outputPanel(r)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .animation(Theme.spring, value: result?.duration)
        .onAppear {
            if let code = initialCode {
                snippet = CodeSnippet(title: "", language: initialLanguage ?? .python, code: code)
            }
        }
        .sheet(isPresented: $showSnippets) { snippetList }
        .sheet(isPresented: $showPreview) {
            PreviewSheet(code: snippet.code, language: "html")
        }
    }

    // MARK: Pieces

    private var toolbar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(CodeLanguage.allCases) { lang in
                    Button {
                        let wasSample = snippet.code == Self.sample(snippet.language) || snippet.code.isEmpty
                        snippet.language = lang
                        if wasSample { snippet.code = Self.sample(lang) }
                        result = nil
                    } label: {
                        Label(lang.label, systemImage: lang.icon)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(snippet.language.label).font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Capsule().fill(Theme.composer))
            }

            Spacer()

            Button {
                snippets.upsert(snippet.titled())
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.composer))
            }
            .foregroundStyle(Theme.textPrimary)
            .accessibilityLabel(tr("บันทึก"))

            Button {
                UIPasteboard.general.string = snippet.code
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: "doc.on.doc")
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.composer))
            }
            .foregroundStyle(Theme.textPrimary)

            Button(action: run) {
                HStack(spacing: 6) {
                    if runner.isRunning {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: snippet.language == .html ? "eye.fill" : "play.fill")
                    }
                    Text(snippet.language == .html ? tr("ดูผล") : tr("รัน"))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Capsule().fill(Theme.accent))
            }
            .disabled(runner.isRunning)
        }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $snippet.code)
                .font(.system(size: 14, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .focused($editorFocused)
                .padding(10)
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.composer))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.composerBorder, lineWidth: 0.5))
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                ForEach(["    ", "(", ")", "[", "]", "{", "}", ":", "=", "\"", "'"], id: \.self) { key in
                    Button(key == "    " ? "⇥" : key) { snippet.code += key }
                }
                Spacer()
                Button(tr("เสร็จ")) { editorFocused = false }
            }
        }
    }

    private var askBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                TextField(result?.error != nil ? tr("ให้ AI แก้ error นี้…") : tr("ให้ AI เขียนหรือแก้โค้ด เช่น \"วาดกราฟ sin\""), text: $askText)
                    .font(.subheadline)
                    .submitLabel(.send)
                    .onSubmit(ask)
                if asking {
                    ProgressView().controlSize(.small)
                } else if !askText.isEmpty || result?.error != nil {
                    Button(action: ask) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 24)).foregroundStyle(Theme.accent)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(Capsule().fill(Theme.composer))
            if let e = askError {
                Text(e).font(.caption).foregroundStyle(.orange).padding(.leading, 14)
            }
        }
    }

    private func outputPanel(_ r: CodeRunResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: r.error == nil ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(r.error == nil ? Color.green : Color.red)
                Text(r.error == nil ? tr("ผลลัพธ์") : tr("มี error"))
                    .font(.footnote.weight(.semibold))
                Text(String(format: "%.2fs", r.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                Button { UIPasteboard.general.string = r.report } label: { Image(systemName: "doc.on.doc") }
                Button { withAnimation(Theme.spring) { result = nil } } label: { Image(systemName: "xmark") }
            }
            .font(.footnote)
            .foregroundStyle(Theme.textSecondary)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !r.output.isEmpty {
                        Text(r.output)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Theme.textPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let e = r.error {
                        Text(e)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(r.images.enumerated()), id: \.offset) { _, img in
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    if r.output.isEmpty && r.error == nil && r.images.isEmpty {
                        Text(tr("(ไม่มีผลลัพธ์ ลองใช้ print() หรือ console.log())"))
                            .font(.footnote)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.composer))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var snippetList: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CodeLanguage.allCases) { lang in
                        Button {
                            snippet = CodeSnippet(title: "", language: lang, code: Self.sample(lang))
                            result = nil
                            showSnippets = false
                        } label: {
                            Label(trf("ใหม่: %@", lang.label), systemImage: "plus")
                        }
                    }
                }
                if !snippets.snippets.isEmpty {
                    Section(tr("ที่บันทึกไว้")) {
                        ForEach(snippets.snippets) { s in
                            Button {
                                snippet = s
                                result = nil
                                showSnippets = false
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).foregroundStyle(Theme.textPrimary)
                                    Text(s.language.label + " · " + s.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                        .onDelete { snippets.snippets.remove(atOffsets: $0) }
                    }
                }
            }
            .navigationTitle(tr("โค้ดของฉัน"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(tr("ปิด")) { showSnippets = false } }
            }
        }
    }

    // MARK: Actions

    private func run() {
        editorFocused = false
        if snippet.language == .html {
            showPreview = true
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { @MainActor in
            let r = await runner.run(snippet.code, language: snippet.language)
            withAnimation(Theme.spring) { result = r }
            UINotificationFeedbackGenerator().notificationOccurred(r.error == nil ? .success : .error)
        }
    }

    /// Asks the AI for new or fixed code and puts it in the editor.
    private func ask() {
        let request = askText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fixing = request.isEmpty && result?.error != nil
        guard !request.isEmpty || fixing else { return }
        editorFocused = false
        asking = true
        askError = nil

        var prompt = "Language: \(snippet.language.label)\n\nCurrent code:\n```\n\(snippet.code)\n```\n"
        if let r = result { prompt += "\nLast run:\n\(r.report)\n" }
        prompt += "\nRequest: " + (fixing ? "Fix the error." : request)

        let system = """
        You write code for a small on-device playground. Python runs in Pyodide (numpy, pandas, matplotlib and other pure-Python packages work; no network, files or input()); JavaScript runs in a browser sandbox (console.log output; no DOM unless HTML); HTML is shown as a page.
        Reply with ONLY the complete code for the editor in one fenced code block, with short comments in the user's language. No explanations outside the code block.
        """
        Task { @MainActor in
            defer { asking = false }
            let model = settings.route(for: [ChatMessage(role: .user, text: "code " + prompt)]).primary
            let req = ChatRequest(model: model.id, provider: model.provider, apiKey: settings.apiKey(for: model.provider),
                                  system: system, messages: [ChatMessage(role: .user, text: prompt)],
                                  maxTokens: 4000, showThinking: false, webSearch: false)
            do {
                let raw = try await AIService.complete(req)
                let code = Self.extractCode(raw)
                guard !code.isEmpty else { askError = tr("AI ไม่ได้ส่งโค้ดกลับมา ลองอีกครั้ง"); return }
                snippet.code = code
                askText = ""
                result = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                askError = error.localizedDescription
            }
        }
    }

    static func extractCode(_ text: String) -> String {
        guard let start = text.range(of: "```") else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let afterFence = text[start.upperBound...]
        let bodyStart = afterFence.firstIndex(of: "\n").map { afterFence.index(after: $0) } ?? afterFence.startIndex
        let rest = afterFence[bodyStart...]
        let end = rest.range(of: "```")?.lowerBound ?? rest.endIndex
        return String(rest[..<end]).trimmingCharacters(in: .newlines)
    }
}

private extension CodeSnippet {
    /// Names an unnamed snippet after its first meaningful line.
    func titled() -> CodeSnippet {
        guard title.isEmpty else { return self }
        var s = self
        let first = code.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? language.label
        let cleaned = first.trimmingCharacters(in: CharacterSet(charactersIn: "#/<!- "))
        s.title = String((cleaned.isEmpty ? language.label : cleaned).prefix(40))
        return s
    }
}
