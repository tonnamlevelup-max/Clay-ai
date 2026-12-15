import SwiftUI
import UIKit
import WebKit

// MARK: - Model

/// One step the AI took in the browser, shown under its reply.
struct BrowserStep: Codable, Hashable {
    var icon: String
    var text: String
    /// What the page looked like right after this step (for the replay).
    var shot: ImageAttachment? = nil
}

/// The AI's web browser: one WKWebView that lives for the whole app session.
/// Sign-ins and cookies persist like in Safari, but separately from Safari.
@MainActor
final class BrowserAgent: NSObject, ObservableObject {
    static let shared = BrowserAgent()

    enum Handoff: Equatable {
        /// A person has to do something on the page (CAPTCHA, sign-in, code, payment).
        case help(String)
        /// The AI wants to press something that can't be undone.
        case confirm(String)
    }

    // What the panel shows.
    @Published var isPanelVisible = false
    @Published var isExpanded = false
    @Published private(set) var isRunning = false
    @Published private(set) var status = ""
    @Published private(set) var steps: [BrowserStep] = []
    @Published private(set) var handoff: Handoff?
    @Published private(set) var pageTitle = ""
    @Published private(set) var pageURL: URL?
    @Published private(set) var progress: Double = 0
    /// The action card that started the current run ("messageID#index").
    @Published private(set) var activeKey: String?

    let webView: WKWebView
    private var handoffContinuation: CheckedContinuation<Bool, Never>?
    private var cancelled = false
    private var observers: [NSKeyValueObservation] = []

    static let maxSteps = 15

    private override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        super.init()
        webView.uiDelegate = self
        webView.navigationDelegate = self
        observers = [
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                let p = view.estimatedProgress
                Task { @MainActor in self?.progress = p }
            },
            webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                let t = view.title ?? ""
                Task { @MainActor in self?.pageTitle = t }
            },
            webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                let u = view.url
                Task { @MainActor in self?.pageURL = u }
            },
        ]
    }

    // MARK: User controls

    func show(expanded: Bool = false) {
        withAnimation(Theme.spring) {
            isPanelVisible = true
            isExpanded = expanded
        }
    }

    func hide() {
        withAnimation(Theme.spring) {
            isPanelVisible = false
            isExpanded = false
        }
    }

    /// Stops the AI (the page stays as it is).
    func stop() {
        cancelled = true
        resolveHandoff(false)
        webView.stopLoading()
    }

    /// "Done, carry on" / "Confirm" (true) or "No" (false).
    func resolveHandoff(_ ok: Bool) {
        handoff = nil
        let c = handoffContinuation
        handoffContinuation = nil
        c?.resume(returning: ok)
    }

    func openInSafari() {
        guard let url = webView.url else { return }
        UIApplication.shared.open(url)
    }

    // MARK: Run a task

    struct RunResult {
        var ok: Bool
        var summary: String
        var steps: [BrowserStep]
    }

    func run(task: String, startURL: String?, key: String, settings: AppSettings) async -> RunResult {
        if isRunning {
            return RunResult(ok: false, summary: tr("เบราว์เซอร์กำลังทำงานอื่นอยู่"), steps: [])
        }
        LiveActivityManager.shared.browserStarted(task: task)
        let result = await runTask(task: task, startURL: startURL, key: key, settings: settings)
        LiveActivityManager.shared.browserFinished(ok: result.ok, summary: result.ok ? result.summary : (result.summary.isEmpty ? tr("ทำไม่สำเร็จ") : result.summary))
        return result
    }

    private func runTask(task: String, startURL: String?, key: String, settings: AppSettings) async -> RunResult {
        if isRunning {
            return RunResult(ok: false, summary: tr("เบราว์เซอร์กำลังทำงานอื่นอยู่"), steps: [])
        }
        isRunning = true
        cancelled = false
        steps = []
        activeKey = key
        status = tr("กำลังเริ่ม…")
        show()
        defer {
            isRunning = false
            activeKey = nil
            status = ""
            handoff = nil
        }

        if let start = startURL, let url = URL(string: start), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            addStep("globe", trf("เปิด %@", url.host ?? start))
            webView.load(URLRequest(url: url))
            await waitForPage()
            await captureLast()
        } else if webView.url == nil {
            webView.load(URLRequest(url: URL(string: "https://www.google.com")!))
            await waitForPage()
        }

        var history: [String] = []
        var lastSignature = ""
        var repeats = 0

        for stepNumber in 1...Self.maxSteps {
            if cancelled { return stopped() }
            status = tr("กำลังอ่านหน้าเว็บ…")
            let page = await snapshot()

            // Pages only a person should deal with: hand over before the AI touches anything.
            if page.captcha {
                let ok = await askUser(.help(tr("ยืนยันว่าไม่ใช่บอท (CAPTCHA) แล้วกด \"เสร็จแล้ว ทำต่อ\"")))
                if !ok || cancelled { return stopped() }
                history.append("\(stepNumber). The user solved a CAPTCHA / bot check.")
                continue
            }

            status = tr("กำลังคิด…")
            guard let commands = await nextCommands(task: task, history: history, page: page, settings: settings),
                  let first = commands.first else {
                return RunResult(ok: false, summary: tr("AI ตอบกลับไม่ได้ ลองใหม่อีกครั้ง"), steps: steps)
            }
            if cancelled { return stopped() }

            let signature = commands.map { "\($0.action)|\($0.id ?? -1)|\($0.text ?? "")|\($0.url ?? "")" }.joined(separator: ";")
            repeats = signature == lastSignature ? repeats + 1 : 0
            lastSignature = signature
            if repeats >= 2 {
                return RunResult(ok: false, summary: "Stuck repeating the same step on \(page.url). Last thought: \(first.thought)", steps: steps)
            }

            // Several actions on the same page in one go (e.g. type + press Enter), until the page changes.
            for command in commands.prefix(4) {
                if cancelled { return stopped() }
                let outcome = await perform(command, page: page, step: stepNumber, history: &history)
                await captureLast()
                switch outcome {
                case .finished(let result): return RunResult(ok: result.ok, summary: result.summary, steps: steps)
                case .pageChanged: break
                case .next: continue
                }
                break
            }
        }
        let page = await snapshot()
        return RunResult(ok: false, summary: "Ran out of steps. Last page: \(page.title) (\(page.url)). Visible text: \(String(page.text.prefix(1500)))", steps: steps)
    }

    private enum StepOutcome {
        case next, pageChanged, finished(RunResult)
    }

    /// Carries out one command. `.pageChanged` ends a batch because element numbers may no longer match.
    private func perform(_ command: Command, page: Page, step stepNumber: Int, history: inout [String]) async -> StepOutcome {
        switch command.action {
        case "done":
            addStep("checkmark.circle", tr("เสร็จแล้ว"))
            return .finished(RunResult(ok: true, summary: command.result ?? command.thought, steps: steps))

        case "fail":
            addStep("xmark.circle", command.result ?? tr("ทำไม่สำเร็จ"))
            return .finished(RunResult(ok: false, summary: command.result ?? command.thought, steps: steps))

        case "ask_user":
            let reason = command.reason ?? command.thought
            addStep("hand.raised", trf("ขอให้คุณช่วย: %@", reason))
            let ok = await askUser(.help(reason))
            if !ok || cancelled { return .finished(stopped()) }
            history.append("\(stepNumber). Asked the user: \(reason) → the user says it's done.")
            return .pageChanged

        case "navigate":
            guard let raw = command.url, let url = URL(string: raw),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                history.append("\(stepNumber). navigate failed: invalid URL")
                return .next
            }
            addStep("globe", trf("เปิด %@", url.host ?? raw))
            status = trf("กำลังเปิด %@…", url.host ?? raw)
            webView.load(URLRequest(url: url))
            await waitForPage()
            history.append("\(stepNumber). Opened \(raw)")
            return .pageChanged

        case "click":
            guard let id = command.id, let element = page.element(id) else {
                history.append("\(stepNumber). click failed: element \(command.id ?? -1) doesn't exist")
                return .pageChanged
            }
            let label = element.label.isEmpty ? "#\(id)" : element.label
            if command.confirm == true || Self.looksIrreversible(label) {
                let ok = await askUser(.confirm(trf("AI จะกด \"%@\"", label)))
                if cancelled { return .finished(stopped()) }
                if !ok {
                    addStep("hand.raised", trf("คุณไม่อนุญาตให้กด \"%@\"", label))
                    history.append("\(stepNumber). The user did NOT allow clicking \"\(label)\". Don't click it; finish with done/fail and explain.")
                    return .pageChanged
                }
            }
            addStep("cursorarrow.click", trf("กด \"%@\"", Self.short(label)))
            status = trf("กำลังกด \"%@\"…", Self.short(label))
            let clicked = await click(id)
            await waitForPage()
            history.append("\(stepNumber). Clicked [\(id)] \"\(label)\"" + (clicked ? "" : " (element not found)"))
            return .pageChanged

        case "type":
            guard let id = command.id, let element = page.element(id) else {
                history.append("\(stepNumber). type failed: element \(command.id ?? -1) doesn't exist")
                return .pageChanged
            }
            if element.isSecret {
                let ok = await askUser(.help(tr("กรอกรหัสผ่านหรือรหัสยืนยันด้วยตัวเอง แล้วกด \"เสร็จแล้ว ทำต่อ\"")))
                if !ok || cancelled { return .finished(stopped()) }
                history.append("\(stepNumber). The user filled in a secret field themselves.")
                return .pageChanged
            }
            let text = command.text ?? ""
            let submit = command.submit == true
            addStep("keyboard", trf("พิมพ์ \"%@\"", Self.short(text)))
            status = trf("กำลังพิมพ์ \"%@\"…", Self.short(text))
            let typed = await typeText(id, text: text, submit: submit)
            if submit { await waitForPage() } else { try? await Task.sleep(nanoseconds: 150_000_000) }
            history.append("\(stepNumber). Typed \"\(text)\" into [\(id)]" + (submit ? " and pressed Enter" : "") + (typed ? "" : " (element not found)"))
            return submit ? .pageChanged : .next

        case "select":
            guard let id = command.id else { return .next }
            let option = command.option ?? command.text ?? ""
            addStep("list.bullet", trf("เลือก \"%@\"", Self.short(option)))
            let ok = await select(id, option: option)
            await waitForIdle()
            history.append("\(stepNumber). Selected \"\(option)\" in [\(id)]" + (ok ? "" : " (option not found)"))
            return .next

        case "scroll":
            let down = (command.direction ?? "down").lowercased() != "up"
            addStep(down ? "arrow.down" : "arrow.up", down ? tr("เลื่อนลง") : tr("เลื่อนขึ้น"))
            _ = await js("window.scrollBy(0, \(down ? 1 : -1) * window.innerHeight * 0.85); true")
            await waitForIdle()
            history.append("\(stepNumber). Scrolled \(down ? "down" : "up")")
            return .pageChanged

        case "back":
            addStep("chevron.backward", tr("ย้อนกลับ"))
            if webView.canGoBack { webView.goBack() }
            await waitForPage()
            history.append("\(stepNumber). Went back")
            return .pageChanged

        default: // wait or anything unknown
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            history.append("\(stepNumber). Waited")
            return .pageChanged
        }
    }

    private func stopped() -> RunResult {
        addStep("stop.circle", tr("หยุดแล้ว"))
        return RunResult(ok: false, summary: "The user stopped the browser task.", steps: steps)
    }

    private func addStep(_ icon: String, _ text: String) {
        withAnimation(Theme.quick) { steps.append(BrowserStep(icon: icon, text: text)) }
        LiveActivityManager.shared.browserProgress(step: steps.count, text: text)
    }

    private func askUser(_ h: Handoff) async -> Bool {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        switch h {
        case .help(let m), .confirm(let m): LiveActivityManager.shared.browserNeedsYou(m)
        }
        status = tr("รอคุณอยู่…")
        withAnimation(Theme.spring) {
            isPanelVisible = true
            isExpanded = true
            handoff = h
        }
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            handoffContinuation = c
        }
        withAnimation(Theme.spring) { isExpanded = false }
        return ok
    }

    static func short(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ")
        return one.count > 40 ? String(one.prefix(40)) + "…" : one
    }

    /// Buttons that buy, pay, book, send or delete: always ask first.
    static func looksIrreversible(_ label: String) -> Bool {
        let l = label.lowercased()
        let words = ["buy", "purchase", "pay", "checkout", "check out", "place order", "order now", "book now", "confirm",
                     "submit", "send", "post", "delete", "remove account", "subscribe",
                     "ซื้อ", "ชำระ", "จ่าย", "สั่งซื้อ", "จอง", "ยืนยัน", "ส่ง", "โพสต์", "ลบ", "สมัคร"]
        return words.contains { l.contains($0) }
    }

    // MARK: Page

    struct Element {
        let id: Int
        let label: String
        let isSecret: Bool
    }

    struct Page {
        var url = ""
        var title = ""
        var elements: [String] = []
        var meta: [Element] = []
        var text = ""
        var captcha = false
        var scroll = ""

        func element(_ id: Int) -> Element? { meta.first { $0.id == id } }
    }

    private static let snapshotJS = """
    (function(){
      const out=[], meta=[]; let n=0;
      const sel='a[href],button,input:not([type=hidden]),textarea,select,[role=button],[role=link],[role=tab],[role=menuitem],[role=option],[role=checkbox],[role=switch],[role=combobox],[role=searchbox],[onclick],[contenteditable=true],summary';
      document.querySelectorAll('[data-clay-id]').forEach(e=>e.removeAttribute('data-clay-id'));
      const vh=window.innerHeight;
      for (const el of document.querySelectorAll(sel)) {
        const r=el.getBoundingClientRect();
        if (r.width<2||r.height<2) continue;
        const st=getComputedStyle(el);
        if (st.visibility==='hidden'||st.display==='none'||st.opacity==='0') continue;
        if (r.bottom<-vh*0.5||r.top>vh*2.5) continue;
        n++; if (n>150) break;
        el.setAttribute('data-clay-id', String(n));
        const tag=el.tagName.toLowerCase();
        const type=(el.getAttribute('type')||'').toLowerCase();
        let label=(el.getAttribute('aria-label')||el.innerText||el.getAttribute('placeholder')||el.getAttribute('title')||el.getAttribute('alt')||el.getAttribute('name')||'').replace(/\\s+/g,' ').trim().slice(0,90);
        if (!label) { const img=el.querySelector('img[alt]'); if (img) label=img.alt.slice(0,90); }
        const secret = type==='password' || /otp|one-time|cvv|cvc|card.?number|cc-number|pin/i.test((el.getAttribute('autocomplete')||'')+' '+(el.getAttribute('name')||'')+' '+(el.id||''));
        let d='['+n+'] '+tag+(type?'('+type+')':'');
        if (tag==='input'||tag==='textarea') {
          d+=' placeholder="'+(el.getAttribute('placeholder')||'').slice(0,50)+'" value="'+(secret?'***':(el.value||'').slice(0,50))+'"';
          if (label) d+=' "'+label+'"';
          if (secret) d+=' (secret: the user must fill this in)';
        } else if (tag==='select') {
          d+=' "'+label.slice(0,40)+'" options: '+Array.from(el.options).slice(0,20).map(o=>o.text.trim()).join(' | ');
        } else {
          d+=' "'+label+'"';
        }
        if (tag==='a') { const h=el.getAttribute('href')||''; if (h && !h.startsWith('javascript')) d+=' -> '+h.slice(0,90); }
        if (r.top<0||r.top>vh) d+=' (off-screen)';
        out.push(d); meta.push({id:n,label:label,secret:secret});
      }
      const body=document.body?document.body.innerText:'';
      const text=body.replace(/\\n{3,}/g,'\\n\\n').slice(0,6000);
      const html=document.documentElement.outerHTML.slice(0,300000);
      const hint=(document.title+' '+body.slice(0,3000)).toLowerCase();
      const frames=Array.from(document.querySelectorAll('iframe')).some(f=>/recaptcha|hcaptcha|turnstile|challenges\\.cloudflare|captcha/i.test(f.src||''));
      const captcha=(frames||/cf-chl|challenge-platform/i.test(html)) && /captcha|robot|human|verify|ยืนยัน|โปรแกรมอัตโนมัติ|just a moment|security check|unusual traffic/.test(hint);
      return JSON.stringify({url:location.href,title:document.title,elements:out,meta:meta,text:text,captcha:captcha,
        scroll:Math.round(scrollY)+' of '+Math.max(0,document.documentElement.scrollHeight-vh)+' px'});
    })()
    """

    /// evaluateJavaScript with a completion handler (the async version can crash when the result is empty).
    private func js(_ script: String) async -> Any? {
        await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            webView.evaluateJavaScript(script) { result, _ in c.resume(returning: result) }
        }
    }

    func snapshot() async -> Page {
        guard let raw = await js(Self.snapshotJS) as? String,
              let data = raw.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return Page(url: webView.url?.absoluteString ?? "", title: webView.title ?? "", text: "(page not readable yet)")
        }
        var page = Page()
        page.url = json["url"] as? String ?? ""
        page.title = json["title"] as? String ?? ""
        page.elements = json["elements"] as? [String] ?? []
        page.text = json["text"] as? String ?? ""
        page.captcha = json["captcha"] as? Bool ?? false
        page.scroll = json["scroll"] as? String ?? ""
        if let meta = json["meta"] as? [[String: Any]] {
            page.meta = meta.compactMap { m in
                guard let id = (m["id"] as? NSNumber)?.intValue else { return nil }
                return Element(id: id, label: m["label"] as? String ?? "", isSecret: m["secret"] as? Bool ?? false)
            }
        }
        return page
    }

    /// Waits until the page has loaded, then until it stops changing (instead of fixed pauses).
    private func waitForPage() async {
        try? await Task.sleep(nanoseconds: 150_000_000)
        var waited = 0
        while waited < 10_000 {
            if cancelled { return }
            let state = await js("document.readyState") as? String
            if !webView.isLoading && state == "complete" { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
            waited += 150
        }
        await waitForIdle()
    }

    /// Resolves once the page has had no DOM changes for 300 ms (at most ~2 s).
    private func waitForIdle() async {
        let script = """
        return await new Promise(resolve => {
          const start = Date.now();
          let timer = null;
          const finish = () => { observer.disconnect(); resolve(true); };
          const observer = new MutationObserver(() => {
            clearTimeout(timer);
            if (Date.now() - start > 2000) { finish(); return; }
            timer = setTimeout(finish, 300);
          });
          observer.observe(document.documentElement, {subtree: true, childList: true, characterData: true});
          timer = setTimeout(finish, 300);
        });
        """
        _ = try? await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
    }

    private func click(_ id: Int) async -> Bool {
        let js = """
        const el = document.querySelector('[data-clay-id="' + id + '"]');
        if (!el) return false;
        el.scrollIntoView({block: 'center'});
        if (el.focus) el.focus();
        const opts = {bubbles: true, cancelable: true, view: window};
        el.dispatchEvent(new PointerEvent('pointerdown', opts));
        el.dispatchEvent(new MouseEvent('mousedown', opts));
        el.dispatchEvent(new PointerEvent('pointerup', opts));
        el.dispatchEvent(new MouseEvent('mouseup', opts));
        el.click();
        return true;
        """
        let result = try? await webView.callAsyncJavaScript(js, arguments: ["id": id], in: nil, contentWorld: .page)
        return (result as? Bool) ?? false
    }

    private func typeText(_ id: Int, text: String, submit: Bool) async -> Bool {
        let js = """
        const el = document.querySelector('[data-clay-id="' + id + '"]');
        if (!el) return false;
        el.scrollIntoView({block: 'center'});
        el.focus();
        if (el.isContentEditable) {
          el.innerText = text;
        } else {
          const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
          const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
          setter.call(el, text);
        }
        el.dispatchEvent(new Event('input', {bubbles: true}));
        el.dispatchEvent(new Event('change', {bubbles: true}));
        if (submit) {
          const key = {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true};
          const notHandled = el.dispatchEvent(new KeyboardEvent('keydown', key));
          el.dispatchEvent(new KeyboardEvent('keypress', key));
          el.dispatchEvent(new KeyboardEvent('keyup', key));
          if (notHandled && el.form) {
            if (el.form.requestSubmit) el.form.requestSubmit(); else el.form.submit();
          }
        }
        return true;
        """
        let result = try? await webView.callAsyncJavaScript(js, arguments: ["id": id, "text": text, "submit": submit], in: nil, contentWorld: .page)
        return (result as? Bool) ?? false
    }

    private func select(_ id: Int, option: String) async -> Bool {
        let js = """
        const el = document.querySelector('[data-clay-id="' + id + '"]');
        if (!el || !el.options) return false;
        const want = option.trim().toLowerCase();
        const opt = Array.from(el.options).find(o => o.text.trim().toLowerCase() === want)
                 || Array.from(el.options).find(o => o.text.trim().toLowerCase().includes(want));
        if (!opt) return false;
        el.value = opt.value;
        el.dispatchEvent(new Event('input', {bubbles: true}));
        el.dispatchEvent(new Event('change', {bubbles: true}));
        return true;
        """
        let result = try? await webView.callAsyncJavaScript(js, arguments: ["id": id, "option": option], in: nil, contentWorld: .page)
        return (result as? Bool) ?? false
    }

    // MARK: AI

    struct Command {
        var action: String
        var thought: String
        var id: Int?
        var text: String?
        var url: String?
        var submit: Bool?
        var direction: String?
        var option: String?
        var reason: String?
        var result: String?
        var confirm: Bool?
    }

    private static let systemPrompt = """
    You control a real web browser inside the Clay iPhone app to finish a task for the user. Each turn you get the current page: URL, title, numbered interactive elements like [12] button "Search", and the visible text.
    Reply with ONE JSON object and nothing else:
    {"thought":"one short sentence","action":"…", …}
    To do several things on the same page at once (faster), send a list; it stops early if the page changes:
    {"thought":"…","actions":[{"action":"type","id":5,"text":"…"},{"action":"click","id":6}]}
    A screenshot of the visible part of the page may be attached; use it together with the element list.

    Actions:
    {"action":"navigate","url":"https://…"}
    {"action":"click","id":12}
    {"action":"type","id":5,"text":"…","submit":true}   (submit presses Enter)
    {"action":"select","id":7,"option":"visible option text"}
    {"action":"scroll","direction":"down"}   (or "up")
    {"action":"back"}
    {"action":"wait"}
    {"action":"ask_user","reason":"…"}   when a person must act: CAPTCHA or "are you human" check, signing in, a password or one-time code, payment details, or a choice only the user can make. Write the reason for the user, in the task's language. The app pauses until they're done.
    {"action":"done","result":"…"}   the task is complete. result = everything the assistant needs to answer: the facts, numbers, times, prices, names and the page URL. Be specific and complete.
    {"action":"fail","result":"why it can't be done"}

    Rules:
    - Be efficient: go straight to a URL when you can, e.g. https://www.google.com/search?q=…, https://www.youtube.com/results?search_query=…, https://www.google.com/maps/search/… . You have at most 15 steps.
    - Only use element ids from the current page. Scroll to see more of a long page.
    - Never type passwords, card numbers or one-time codes; use ask_user.
    - Before clicking anything that buys, pays, books, sends, posts, deletes or submits a form, add "confirm":true; the app asks the user first.
    - Close cookie banners and pop-ups if they block the page (choose the most privacy-friendly option).
    - If an action didn't change the page, try a different way instead of repeating it.
    - When the answer is already visible, finish with done right away.
    """

    private func nextCommands(task: String, history: [String], page: Page, settings: AppSettings) async -> [Command]? {
        var prompt = "Task: \(task)\n\n"
        if !history.isEmpty {
            prompt += "Steps so far:\n" + history.suffix(12).joined(separator: "\n") + "\n\n"
        }
        prompt += "Current page\nURL: \(page.url)\nTitle: \(page.title)\nScroll: \(page.scroll)\n\n"
        prompt += "Interactive elements:\n" + (page.elements.isEmpty ? "(none)" : page.elements.joined(separator: "\n")) + "\n\n"
        prompt += "Visible text:\n" + (page.text.isEmpty ? "(empty)" : page.text)

        // Models that can see get a screenshot too: buttons drawn as pictures, layouts, maps.
        var screenshot: ImageAttachment?
        defer { if let shot = screenshot { ImageStore.delete(shot) } }

        for model in Self.models(settings) {
            var message = ChatMessage(role: .user, text: prompt)
            if model.provider.supportsAttachments {
                if screenshot == nil { screenshot = await takeScreenshot() }
                if let shot = screenshot {
                    message.images = [shot]
                    message.text = "[Screenshot of the visible part of the page attached]\n\n" + prompt
                }
            }
            let request = ChatRequest(model: model.id, provider: model.provider, apiKey: settings.apiKey(for: model.provider),
                                      system: Self.systemPrompt, messages: [message],
                                      maxTokens: 1500, showThinking: false, webSearch: false)
            guard let raw = try? await AIService.complete(request) else { continue }
            let commands = Self.parse(raw)
            if !commands.isEmpty { return commands }
        }
        return nil
    }

    /// Screenshot for the replay, attached to the newest step.
    private func captureLast() async {
        guard !steps.isEmpty, steps[steps.count - 1].shot == nil else { return }
        let shot = await takeScreenshot()
        guard !steps.isEmpty, let shot else { return }
        steps[steps.count - 1].shot = shot
    }

    private func takeScreenshot() async -> ImageAttachment? {
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = NSNumber(value: 600)
        let image: UIImage? = await withCheckedContinuation { (c: CheckedContinuation<UIImage?, Never>) in
            webView.takeSnapshot(with: config) { image, _ in c.resume(returning: image) }
        }
        guard let jpeg = image?.jpegData(compressionQuality: 0.6) else { return nil }
        return ImageStore.save(imageData: jpeg)
    }

    /// The chosen model when one is picked, otherwise a fast one; the other provider as a backup.
    private static func models(_ settings: AppSettings) -> [ModelOption] {
        var list: [ModelOption] = []
        let current = settings.currentModel
        if !current.isAuto && !current.isLocked { list.append(current) }
        if !settings.apiKey(for: .gemini).isEmpty { list.append(.flashLite) }
        if !settings.apiKey(for: .groq).isEmpty { list.append(.gptOss120) }
        var seen = Set<String>()
        return list.filter { seen.insert($0.id).inserted }
    }

    /// One command, or {"actions":[…]} for several on the same page.
    static func parse(_ raw: String) -> [Command] {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end,
              let data = String(raw[start...end]).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        if let list = obj["actions"] as? [[String: Any]] {
            let thought = obj["thought"] as? String ?? ""
            return list.compactMap { command(from: $0, thought: thought) }
        }
        return command(from: obj, thought: "").map { [$0] } ?? []
    }

    private static func command(from obj: [String: Any], thought: String) -> Command? {
        guard let action = (obj["action"] as? String)?.lowercased() else { return nil }
        func int(_ k: String) -> Int? {
            if let n = obj[k] as? NSNumber { return n.intValue }
            if let s = obj[k] as? String { return Int(s.filter { $0.isNumber }) }
            return nil
        }
        func bool(_ k: String) -> Bool? {
            if let b = obj[k] as? Bool { return b }
            if let s = obj[k] as? String { return s.lowercased() == "true" }
            return nil
        }
        return Command(action: action,
                       thought: obj["thought"] as? String ?? thought,
                       id: int("id"),
                       text: obj["text"] as? String,
                       url: obj["url"] as? String,
                       submit: bool("submit"),
                       direction: obj["direction"] as? String,
                       option: obj["option"] as? String,
                       reason: obj["reason"] as? String,
                       result: obj["result"] as? String,
                       confirm: bool("confirm"))
    }
}

// MARK: - Web view delegates

extension BrowserAgent: WKUIDelegate, WKNavigationDelegate {
    /// Links that open a new window load in the same view instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    /// App links (tel:, maps, app stores…) leave the browser.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .allow }
        if ["http", "https", "about", "data", "blob", "javascript"].contains(scheme) { return .allow }
        if navigationAction.navigationType == .linkActivated {
            _ = await UIApplication.shared.open(url)
        }
        return .cancel
    }
}

// MARK: - Panel

struct BrowserWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// The browser floating over the chat. Small while the AI works, full screen when you need to help.
struct BrowserPanel: View {
    @ObservedObject var browser = BrowserAgent.shared

    var body: some View {
        GeometryReader { geo in
            if browser.isPanelVisible {
                VStack(spacing: 0) {
                    toolbar
                    if case .some(let handoff) = browser.handoff {
                        handoffBar(handoff)
                    }
                    ZStack(alignment: .top) {
                        BrowserWebView(webView: browser.webView)
                        if browser.progress < 1 && browser.progress > 0 {
                            ProgressView(value: browser.progress)
                                .progressViewStyle(.linear)
                                .tint(Theme.accent)
                        }
                    }
                    .allowsHitTesting(browser.isExpanded || !browser.isRunning)
                    if browser.isRunning && browser.handoff == nil {
                        statusBar
                    }
                }
                .frame(height: browser.isExpanded ? geo.size.height : min(geo.size.height * 0.46, 380))
                .background(Theme.composer)
                .clipShape(RoundedRectangle(cornerRadius: browser.isExpanded ? 0 : 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: browser.isExpanded ? 0 : 20, style: .continuous)
                        .stroke(Theme.composerBorder, lineWidth: browser.isExpanded ? 0 : 0.5)
                )
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
                .padding(.horizontal, browser.isExpanded ? 0 : 12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .allowsHitTesting(browser.isPanelVisible)
        .padding(.top, browser.isExpanded ? 0 : 62)
        .ignoresSafeArea(.container, edges: browser.isExpanded ? .all : [])
        .animation(Theme.spring, value: browser.isExpanded)
        .animation(Theme.spring, value: browser.isPanelVisible)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button { if browser.webView.canGoBack { browser.webView.goBack() } } label: {
                Image(systemName: "chevron.backward").frame(width: 30, height: 30)
            }
            .disabled(browser.isRunning)

            VStack(alignment: .leading, spacing: 0) {
                Text(browser.pageTitle.isEmpty ? tr("เบราว์เซอร์") : browser.pageTitle)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Text(browser.pageURL?.host ?? "")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                Button { browser.webView.reload() } label: { Label(tr("โหลดใหม่"), systemImage: "arrow.clockwise") }
                Button { browser.openInSafari() } label: { Label(tr("เปิดใน Safari"), systemImage: "safari") }
            } label: {
                Image(systemName: "ellipsis").frame(width: 30, height: 30)
            }

            Button { browser.isExpanded.toggle() } label: {
                Image(systemName: browser.isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 30, height: 30)
            }

            if browser.isRunning {
                Button { browser.stop() } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.red))
                }
                .accessibilityLabel(tr("หยุด"))
            } else {
                Button { browser.hide() } label: {
                    Image(systemName: "xmark").frame(width: 30, height: 30)
                }
            }
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .padding(.top, browser.isExpanded ? 50 : 0)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini)
            Text(browser.status)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            Spacer()
            Text(trf("ขั้นที่ %@", browser.steps.count))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func handoffBar(_ handoff: BrowserAgent.Handoff) -> some View {
        let isConfirm: Bool
        let message: String
        switch handoff {
        case .help(let m): isConfirm = false; message = m
        case .confirm(let m): isConfirm = true; message = m
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text(isConfirm ? "⚠️" : "🙋")
                VStack(alignment: .leading, spacing: 2) {
                    Text(isConfirm ? tr("ยืนยันก่อนทำ") : tr("ต้องการให้คุณช่วย"))
                        .font(.subheadline.weight(.semibold))
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            HStack(spacing: 8) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    browser.resolveHandoff(true)
                } label: {
                    Text(isConfirm ? tr("ยืนยัน") : tr("เสร็จแล้ว ทำต่อ"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(Capsule().fill(Theme.accent))
                }
                Button {
                    if isConfirm { browser.resolveHandoff(false) } else { browser.stop() }
                } label: {
                    Text(isConfirm ? tr("ไม่ใช่") : tr("หยุดงานนี้"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(Capsule().fill(Theme.background))
                }
            }
        }
        .padding(12)
        .background(Theme.accent.opacity(0.10))
    }
}

// MARK: - Steps under a reply

/// "Used the browser (5 steps) ⌄", like Claude. Steps with a screenshot open the replay.
struct BrowserStepsView: View {
    let steps: [BrowserStep]
    var live = false
    @State private var expanded = false
    @State private var replay: ReplayStart?
    @ObservedObject private var browser = BrowserAgent.shared

    struct ReplayStart: Identifiable { let index: Int; var id: Int { index } }

    private var shotCount: Int { steps.filter { $0.shot != nil }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(Theme.quick) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(trf("ใช้เบราว์เซอร์ (%@ ขั้น)", steps.count))
                            .font(.footnote.weight(.medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(expanded || live ? 180 : 0))
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)

                if shotCount > 0 {
                    Button {
                        replay = ReplayStart(index: 0)
                    } label: {
                        Label(tr("ย้อนดู"), systemImage: "play.rectangle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                if live && browser.isRunning {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        browser.stop()
                    } label: {
                        Label(tr("หยุด"), systemImage: "stop.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Color.red))
                    }
                    .buttonStyle(.plain)
                }
            }

            if expanded || live {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(spacing: 0) {
                                Circle().fill(Theme.textTertiary).frame(width: 6, height: 6).padding(.top, 6)
                                if i < steps.count - 1 {
                                    Rectangle().fill(Theme.divider).frame(width: 1).frame(maxHeight: .infinity)
                                }
                            }
                            .frame(width: 8)
                            Label(step.text, systemImage: step.icon)
                                .font(.footnote)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.bottom, 8)
                            Spacer(minLength: 4)
                            if let shot = step.shot, let img = ImageStore.image(for: shot) {
                                Button {
                                    let index = steps.prefix(i + 1).filter { $0.shot != nil }.count - 1
                                    replay = ReplayStart(index: max(0, index))
                                } label: {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 46, height: 30)
                                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Theme.divider, lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .padding(.bottom, 6)
                            }
                        }
                    }
                }
                .padding(.leading, 2)
                .transition(.opacity)
            }
        }
        .fullScreenCover(item: $replay) { start in
            BrowserReplayView(steps: steps.filter { $0.shot != nil }, start: start.index)
        }
    }
}

/// Swipe through what the AI saw and did, step by step.
struct BrowserReplayView: View {
    let steps: [BrowserStep]
    let start: Int
    @State private var index = 0
    @State private var playing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                    }
                    Spacer()
                    Text(trf("ขั้นที่ %@ / %@", index + 1, steps.count))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                    Spacer()
                    Button { playing.toggle() } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Color.white.opacity(0.12)))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)

                TabView(selection: $index) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                        VStack(spacing: 14) {
                            if let shot = step.shot, let img = ImageStore.image(for: shot) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .padding(.horizontal, 16)
                            }
                            Label(step.text, systemImage: step.icon)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                            Spacer(minLength: 0)
                        }
                        .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
            }
        }
        .onAppear { index = min(max(0, start), max(0, steps.count - 1)) }
        .task(id: playing) {
            guard playing else { return }
            while playing && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                if !playing { break }
                withAnimation { index = index + 1 < steps.count ? index + 1 : 0 }
            }
        }
    }
}
