import SwiftUI
import UIKit
import WebKit

// MARK: - Model

struct Artifact: Identifiable, Hashable {
    var id: String
    var type: String
    var title: String
    var language: String
    var content: String
    var isComplete: Bool

    var typeLabel: String {
        switch type {
        case "html": return tr("หน้าเว็บ")
        case "react": return "React"
        case "svg": return tr("ภาพ SVG")
        case "mermaid": return tr("แผนภาพ")
        case "markdown": return tr("เอกสาร")
        default: return language.isEmpty ? tr("โค้ด") : trf("โค้ด %@", language)
        }
    }

    var icon: String {
        switch type {
        case "html": return "globe"
        case "react": return "atom"
        case "svg": return "photo"
        case "mermaid": return "point.3.connected.trianglepath.dotted"
        case "markdown": return "doc.text"
        default: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// Language name for the syntax highlighter in code view.
    var codeLanguage: String {
        switch type {
        case "react": return "javascript"
        case "html", "svg": return "html"
        case "markdown": return "markdown"
        case "mermaid": return "mermaid"
        default: return language
        }
    }

    var canPreview: Bool {
        ["html", "react", "svg", "mermaid", "markdown"].contains(type)
    }

    var fileExtension: String {
        switch type {
        case "markdown": return "md"
        case "code":
            let map = ["python": "py", "javascript": "js", "typescript": "ts", "swift": "swift", "java": "java",
                       "kotlin": "kt", "c": "c", "cpp": "cpp", "c++": "cpp", "csharp": "cs", "go": "go",
                       "rust": "rs", "ruby": "rb", "php": "php", "sql": "sql", "bash": "sh", "shell": "sh",
                       "json": "json", "css": "css", "yaml": "yml"]
            return map[language.lowercased()] ?? "txt"
        default: return "html"
        }
    }
}

struct ArtifactSummary: Identifiable {
    let artifact: Artifact
    let versions: Int
    var id: String { artifact.id }
}

/// A chart or small diagram shown directly inside a reply.
struct InlineVisual: Hashable {
    var type: String      // chart, mermaid, svg, html
    var title: String
    var content: String
    var isComplete: Bool
}

/// A downloadable text-based file the AI wrote (CSV, Markdown, code…).
struct GeneratedFile: Hashable {
    var name: String
    var content: String
    var isComplete: Bool
}

enum ArtifactSegment: Identifiable {
    case markdown(Int, String)
    case artifact(Int, Artifact)
    case visual(Int, InlineVisual)
    case file(Int, GeneratedFile)
    case action(Int, AgentAction)

    var id: Int {
        switch self {
        case .markdown(let i, _): return i
        case .artifact(let i, _): return i
        case .visual(let i, _): return i
        case .file(let i, _): return i
        case .action(let i, _): return i
        }
    }
}

// MARK: - Parsing

enum ArtifactParser {
    private static let openRegex = try? NSRegularExpression(pattern: "<(artifact|visual|file|action)\\b([^>]*)>", options: [.caseInsensitive])
    private static let tagNames = ["<artifact", "<visual", "<file", "<action"]

    private static func containsTag(_ text: String) -> Bool {
        tagNames.contains { text.range(of: $0, options: .caseInsensitive) != nil }
    }
    private static let attrRegex = try? NSRegularExpression(pattern: "([A-Za-z_]+)\\s*=\\s*\"([^\"]*)\"")

    static let visualInstructions = """
    Inline visuals: when a chart or a small diagram would make an answer clearer, embed it right in your reply (not as an artifact):
    <visual type="chart" title="Short title">{"type":"bar","labels":["Jan","Feb","Mar"],"datasets":[{"label":"Sales","data":[12,19,7]}]}</visual>
    - chart: JSON only. "type" is bar, line, area or pie. "labels" are the categories; every dataset has a "label" and numeric "data" with one number per label. For pie use one dataset.
    - mermaid: <visual type="mermaid" title="...">flowchart TD ...</visual> for flowcharts, timelines, sequence or mind-map diagrams.
    - svg: <visual type="svg" title="...">...</visual> for a small illustration.
    Use visuals only when they genuinely help, keep them small, and still explain in words. Use artifacts instead for full web pages, apps or long documents.
    """

    static let fileInstructions = """
    Files: when the user asks for a file to download or save (a spreadsheet, CSV, text, Markdown, JSON, a code file, an HTML page, etc.), write it as:
    <file name="descriptive-name.ext">raw file content</file>
    For a simple data table CSV is fine. Put the raw content directly inside the tag, with no code fences. Briefly say what the file contains.

    Office files: the app turns these into real Microsoft Office files, so use them whenever the user asks for Excel, Word, PowerPoint, a spreadsheet with formulas, a formatted document, or slides/a presentation:
    - Excel: <file name="name.xlsx"> with JSON only: {"sheets":[{"name":"Budget","rows":[["Item","Cost"],["Rent",12000],["Food",4500],["Total","=SUM(B2:B3)"]]}]}. The first row is the header (styled and frozen). Use JSON numbers for numbers, and strings starting with "=" for Excel formulas (A1 references, rows counted from 1 including the header). Several sheets are allowed.
    - Word: <file name="name.docx"> with Markdown: # headings, paragraphs, **bold**, *italic*, - bullets, 1. numbered lists, > quotes, ``` code ```, and | tables |.
    - PowerPoint: <file name="name.pptx"> with Markdown slides separated by a line containing only ---. Slide 1: "# Title" and an optional subtitle line (a cover slide). Other slides: "## Slide title" then 3–6 short "- " bullet points (indent two spaces for a sub-point). Keep text short; no speaker notes, images or code.
    Write file names in the user's language when natural. Don't also paste the same content as an artifact.
    """

    static let systemInstructions = """
    You can create artifacts: substantial, self-contained content the user may want to view, run, reuse or edit, such as web pages, interactive apps and games, React components, SVG graphics, diagrams, or long documents. Do not use artifacts for short code snippets (under ~20 lines), simple answers or conversational replies.

    Format exactly like this:
    <artifact id="kebab-case-id" type="TYPE" title="Short title">
    CONTENT
    </artifact>

    TYPE must be one of:
    - html: a complete single-file web page with inline CSS and JavaScript. Make it mobile-friendly (it is shown on a phone).
    - react: one React function component with a default export and no required props. Import hooks with `import { useState } from 'react'`. Tailwind CSS classes are available. Do not import any other library.
    - svg: SVG markup only.
    - mermaid: Mermaid diagram syntax only.
    - markdown: a long document written in Markdown.
    - code: any other code; also add language="python" (or the right language).

    Rules: put the raw content directly inside the tag with no Markdown code fences. Write a short sentence before or after the artifact, but never repeat its content outside it. To update an existing artifact, output the full new content using the same id; this creates a new version. Use at most two artifacts per reply.
    """

    static func segments(_ text: String) -> [ArtifactSegment] {
        guard containsTag(text), let regex = openRegex else {
            let visible = trimPartialTag(text)
            return visible.isEmpty ? [] : [.markdown(0, visible)]
        }

        var result: [ArtifactSegment] = []
        let ns = text as NSString
        var cursor = 0
        var counter = 0
        var actionCounter = 0

        while cursor < ns.length {
            let searchRange = NSRange(location: cursor, length: ns.length - cursor)
            guard let open = regex.firstMatch(in: text, range: searchRange) else { break }

            if open.range.location > cursor {
                let md = ns.substring(with: NSRange(location: cursor, length: open.range.location - cursor))
                if !md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    result.append(.markdown(counter, md))
                    counter += 1
                }
            }

            let tag = ns.substring(with: open.range(at: 1)).lowercased()
            let attrs = attributes(ns.substring(with: open.range(at: 2)))
            let contentStart = open.range.location + open.range.length
            let closeRange = ns.range(of: "</\(tag)>", options: .caseInsensitive,
                                      range: NSRange(location: contentStart, length: ns.length - contentStart))
            let complete = closeRange.location != NSNotFound
            let contentEnd = complete ? closeRange.location : ns.length
            let raw = ns.substring(with: NSRange(location: contentStart, length: contentEnd - contentStart))

            if tag == "visual" {
                let vtype = (attrs["type"] ?? "chart").lowercased()
                result.append(.visual(counter, InlineVisual(
                    type: ["chart", "mermaid", "svg", "html"].contains(vtype) ? vtype : "html",
                    title: attrs["title"] ?? "",
                    content: cleanContent(raw),
                    isComplete: complete)))
                counter += 1
                cursor = complete ? closeRange.location + closeRange.length : ns.length
                continue
            }
            if tag == "action" {
                // Also accept a self-closing <action … />.
                let rawAttrs = ns.substring(with: open.range(at: 2))
                let selfClosing = rawAttrs.trimmingCharacters(in: .whitespaces).hasSuffix("/")
                result.append(.action(counter, AgentAction(
                    index: actionCounter,
                    type: attrs["type"] ?? "",
                    attrs: attrs,
                    body: selfClosing ? "" : cleanContent(raw),
                    isComplete: selfClosing || complete)))
                counter += 1
                actionCounter += 1
                if selfClosing {
                    cursor = contentStart
                } else {
                    cursor = complete ? closeRange.location + closeRange.length : ns.length
                }
                continue
            }
            if tag == "file" {
                result.append(.file(counter, GeneratedFile(
                    name: attrs["name"] ?? "file.txt",
                    content: cleanContent(raw),
                    isComplete: complete)))
                counter += 1
                cursor = complete ? closeRange.location + closeRange.length : ns.length
                continue
            }

            let type = (attrs["type"] ?? "html").lowercased()
            let artifact = Artifact(
                id: attrs["id"] ?? "artifact",
                type: ["html", "react", "svg", "mermaid", "markdown", "code"].contains(type) ? type : "code",
                title: attrs["title"] ?? "Artifact",
                language: attrs["language"] ?? (type == "code" ? "" : type),
                content: cleanContent(raw),
                isComplete: complete
            )
            result.append(.artifact(counter, artifact))
            counter += 1
            cursor = complete ? closeRange.location + closeRange.length : ns.length
        }

        if cursor < ns.length {
            var md = ns.substring(from: cursor)
            // Hide a half-streamed opening tag like "<artifact id=" until it is complete.
            for name in tagNames {
                if let r = md.range(of: name, options: [.backwards, .caseInsensitive]),
                   !md[r.lowerBound...].contains(">") {
                    md = String(md[..<r.lowerBound])
                }
            }
            md = trimPartialTag(md)
            if !md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result.append(.markdown(counter, md))
            }
        }
        return result
    }

    /// Removes a trailing "<", "<ar", "<artif"… that may be the start of an artifact tag still streaming in.
    private static func trimPartialTag(_ text: String) -> String {
        guard let lt = text.lastIndex(of: "<") else { return text }
        let tail = text[lt...].lowercased()
        for name in tagNames where tail.count <= name.count && name.hasPrefix(tail) {
            return String(text[..<lt])
        }
        return text
    }

    static func actions(in text: String) -> [AgentAction] {
        segments(text).compactMap {
            if case .action(_, let a) = $0 { return a }
            return nil
        }
    }

    static func artifacts(in text: String) -> [Artifact] {
        segments(text).compactMap {
            if case .artifact(_, let a) = $0 { return a }
            return nil
        }
    }

    /// All finished versions of one artifact across a chat, oldest first.
    static func versions(of artifactID: String, in messages: [ChatMessage]) -> [Artifact] {
        messages
            .filter { $0.role == .assistant && !$0.isError }
            .flatMap { artifacts(in: $0.text) }
            .filter { $0.id == artifactID && $0.isComplete }
    }

    /// Latest version of every artifact in a chat, newest first, with version counts.
    static func latest(in messages: [ChatMessage]) -> [ArtifactSummary] {
        var order: [String] = []
        var latest: [String: Artifact] = [:]
        var counts: [String: Int] = [:]
        for m in messages where m.role == .assistant && !m.isError {
            for a in artifacts(in: m.text) where a.isComplete {
                if latest[a.id] == nil { order.append(a.id) }
                latest[a.id] = a
                counts[a.id, default: 0] += 1
            }
        }
        return order.reversed().compactMap { id in
            guard let a = latest[id] else { return nil }
            return ArtifactSummary(artifact: a, versions: counts[id] ?? 1)
        }
    }

    static func containsArtifacts(_ messages: [ChatMessage]) -> Bool {
        messages.contains { $0.role == .assistant && $0.text.range(of: "<artifact", options: .caseInsensitive) != nil }
    }

    /// History sent to the model keeps artifacts intact so they can be updated later.
    static func stripArtifactsForHistory(_ text: String) -> String { text }

    /// Replaces artifacts with their titles (for read-aloud).
    static func stripArtifacts(_ text: String) -> String {
        segments(text).map { seg -> String in
            switch seg {
            case .markdown(_, let t): return t
            case .artifact(_, let a): return "\n(\(a.title))\n"
            case .visual(_, let v): return v.title.isEmpty ? "" : "\n(\(v.title))\n"
            case .file(_, let f): return "\n(\(f.name))\n"
            case .action: return ""
            }
        }.joined()
    }

    private static func attributes(_ s: String) -> [String: String] {
        guard let regex = attrRegex else { return [:] }
        let ns = s as NSString
        var dict: [String: String] = [:]
        for m in regex.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            dict[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
        }
        return dict
    }

    private static func cleanContent(_ raw: String) -> String {
        var lines = raw.components(separatedBy: "\n")
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces).hasPrefix("```") { lines.removeFirst() }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces) == "```" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}

// MARK: - HTML documents for preview

enum ArtifactRenderer {
    static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static let head = """
    <meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    """

    private static let errorHandler = """
    <div id="__err" style="display:none;color:#b00020;background:#fff0f0;padding:12px;margin:8px;border-radius:8px;white-space:pre-wrap;font:13px ui-monospace,monospace"></div>
    <script>
    window.addEventListener('error', function(e){ var d=document.getElementById('__err'); d.style.display='block'; d.textContent='Error: '+(e.message||e); });
    </script>
    """

    static func html(for a: Artifact) -> String {
        switch a.type {
        case "svg":
            return """
            <!DOCTYPE html><html><head>\(head)
            <style>html,body{margin:0;min-height:100%;display:flex;align-items:center;justify-content:center;background:#fff}svg{max-width:100%;height:auto}</style>
            </head><body>\(a.content)</body></html>
            """

        case "mermaid":
            return """
            <!DOCTYPE html><html><head>\(head)
            <style>body{margin:0;padding:16px;background:#fff;font-family:-apple-system,system-ui,sans-serif}.mermaid{display:flex;justify-content:center}</style>
            </head><body>\(errorHandler)
            <pre class="mermaid">\(escapeHTML(a.content))</pre>
            <script type="module">
            import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs';
            mermaid.initialize({ startOnLoad: true, theme: 'default' });
            </script>
            </body></html>
            """

        case "react":
            let (code, name) = prepareReact(a.content)
            return """
            <!DOCTYPE html><html><head>\(head)
            <script src="https://cdn.tailwindcss.com"></script>
            <script crossorigin src="https://cdn.jsdelivr.net/npm/react@18/umd/react.production.min.js"></script>
            <script crossorigin src="https://cdn.jsdelivr.net/npm/react-dom@18/umd/react-dom.production.min.js"></script>
            <script src="https://cdn.jsdelivr.net/npm/@babel/standalone/babel.min.js"></script>
            <style>body{margin:0;font-family:-apple-system,system-ui,sans-serif}</style>
            </head><body>\(errorHandler)
            <div id="root"></div>
            <script type="text/babel" data-presets="react">
            const { useState, useEffect, useRef, useMemo, useCallback, useReducer, useContext, createContext, Fragment, useLayoutEffect, useId } = React;
            \(code)
            ReactDOM.createRoot(document.getElementById('root')).render(React.createElement(\(name)));
            </script>
            </body></html>
            """

        case "markdown", "code":
            return """
            <!DOCTYPE html><html><head>\(head)</head>
            <body><pre style="white-space:pre-wrap;font:14px ui-monospace,monospace;padding:12px">\(escapeHTML(a.content))</pre></body></html>
            """

        default: // html
            let lower = a.content.lowercased()
            if lower.contains("<html") || lower.contains("<!doctype") {
                return a.content
            }
            return """
            <!DOCTYPE html><html><head>\(head)</head><body>\(a.content)</body></html>
            """
        }
    }

    /// Removes ES module syntax so the component can run with Babel standalone.
    private static func prepareReact(_ source: String) -> (code: String, componentName: String) {
        var name = "App"
        var lines: [String] = []
        for line in source.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("import ") { continue }
            if t.hasPrefix("export default ") && !t.contains("function") && !t.contains("class ") {
                // e.g. "export default App;"
                let rest = t.dropFirst("export default ".count)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "; "))
                if !rest.isEmpty, rest.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
                    name = rest
                } else {
                    // e.g. "export default () => { ... }"
                    lines.append(line.replacingOccurrences(of: "export default ", with: "const App = "))
                    name = "App"
                }
                continue
            }
            lines.append(line)
        }
        var code = lines.joined(separator: "\n")

        if let regex = try? NSRegularExpression(pattern: "export\\s+default\\s+(function|class)\\s+([A-Za-z_][A-Za-z0-9_]*)") {
            let ns = code as NSString
            if let m = regex.firstMatch(in: code, range: NSRange(location: 0, length: ns.length)) {
                name = ns.substring(with: m.range(at: 2))
            }
            code = regex.stringByReplacingMatches(in: code, range: NSRange(location: 0, length: ns.length), withTemplate: "$1 $2")
        }
        if code.contains("export default function") {
            code = code.replacingOccurrences(of: "export default function", with: "function App")
            name = "App"
        }
        code = code.replacingOccurrences(of: "export const ", with: "const ")
            .replacingOccurrences(of: "export function ", with: "function ")
        return (code, name)
    }
}

// MARK: - Card shown in the chat

struct ArtifactCard: View {
    let artifact: Artifact
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.accent.opacity(0.14))
                    Image(systemName: artifact.icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 3) {
                    Text(artifact.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(artifact.isComplete
                         ? trf("%@ · แตะเพื่อเปิด", artifact.typeLabel)
                         : trf("กำลังสร้าง… %@ บรรทัด", artifact.content.components(separatedBy: "\n").count))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                if artifact.isComplete {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ProgressView()
                }
            }
            .padding(12)
            .background(Theme.composer)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!artifact.isComplete)
    }
}

/// Message text with artifacts shown as cards.
struct MessageBodyView: View {
    let text: String
    var messageID: UUID? = nil
    var actionResults: [String: AgentResult] = [:]
    var isStreaming = false
    var onOpenArtifact: (Artifact) -> Void

    var body: some View {
        let segments = ArtifactParser.segments(text)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(segments) { segment in
                switch segment {
                case .markdown(_, let t):
                    MarkdownView(text: t)
                case .artifact(_, let a):
                    ArtifactCard(artifact: a) { onOpenArtifact(a) }
                case .visual(_, let v):
                    InlineVisualView(visual: v)
                case .file(_, let f):
                    GeneratedFileCard(file: f)
                case .action(_, let a):
                    if let messageID = messageID {
                        AgentActionCard(action: a, result: actionResults[String(a.index)],
                                        messageID: messageID, isStreaming: isStreaming)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Full-screen viewer

struct ArtifactRef: Identifiable {
    let id = UUID()
    let artifactID: String
    let content: String
}

struct ArtifactViewer: View {
    let versions: [Artifact]
    @State private var index: Int
    @State private var showCode = false
    @State private var copied = false
    @State private var share: SharedFile?
    @State private var exporting = false
    @State private var compare: CompareTarget?
    @Environment(\.dismiss) private var dismiss

    struct CompareTarget: Identifiable { let id = UUID(); let old: String; let new: String; let title: String }

    init(versions: [Artifact], initialIndex: Int) {
        self.versions = versions
        _index = State(initialValue: max(0, min(initialIndex, versions.count - 1)))
    }

    private var current: Artifact? {
        guard !versions.isEmpty else { return nil }
        return versions[max(0, min(index, versions.count - 1))]
    }

    var body: some View {
        NavigationStack {
            Group {
                if let a = current {
                    if showCode || !a.canPreview {
                        codeView(a)
                    } else if a.type == "markdown" {
                        ScrollView {
                            MarkdownView(text: a.content)
                                .padding(16)
                        }
                        .background(Theme.background)
                    } else {
                        WebPreview(html: ArtifactRenderer.html(for: a))
                            .background(Color.white)
                    }
                } else {
                    Text(tr("ไม่พบ Artifact"))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(current?.title ?? "Artifact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ปิด")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let a = current {
                        Menu {
                            if a.canPreview {
                                Button {
                                    showCode.toggle()
                                } label: {
                                    Label(showCode ? tr("ดูพรีวิว") : tr("ดูโค้ด"),
                                          systemImage: showCode ? "eye" : "chevron.left.forwardslash.chevron.right")
                                }
                            }
                            Button {
                                UIPasteboard.general.string = a.content
                            } label: {
                                Label(tr("คัดลอกโค้ด"), systemImage: "doc.on.doc")
                            }
                            if let url = exportFile(a) {
                                ShareLink(item: url) {
                                    Label(trf("แชร์เป็นไฟล์ .%@", a.fileExtension), systemImage: "square.and.arrow.up")
                                }
                            }
                            if a.canPreview {
                                Button {
                                    exportPDF(a)
                                } label: {
                                    Label(tr("ส่งออกเป็น PDF"), systemImage: "doc.richtext")
                                }
                                if a.type != "markdown" {
                                    Button {
                                        exportImage(a)
                                    } label: {
                                        Label(tr("บันทึกเป็นรูปภาพ"), systemImage: "photo")
                                    }
                                }
                            }
                            if versions.count > 1 && index > 0 {
                                Button {
                                    compare = CompareTarget(old: versions[index - 1].content, new: a.content,
                                                            title: "v\(index) → v\(index + 1)")
                                } label: {
                                    Label(tr("ดูว่าเปลี่ยนอะไรจากเวอร์ชันก่อน"), systemImage: "plus.forwardslash.minus")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
            .overlay {
                if exporting {
                    ProgressView(tr("กำลังส่งออก…"))
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .sheet(item: $share) { f in ShareSheet(items: [f.url]).presentationDetents([.medium, .large]) }
            .sheet(item: $compare) { c in
                DiffSheet(path: c.title, old: c.old, new: c.new)
            }
        }
    }

    private func exportPDF(_ a: Artifact) {
        if a.type == "markdown" {
            if let url = FileExporter.pdf(for: a.content, title: a.title) { share = SharedFile(url: url) }
            return
        }
        exporting = true
        Task { @MainActor in
            let url = await ArtifactSnapshot.pdf(html: ArtifactRenderer.html(for: a), title: a.title)
            exporting = false
            if let url { share = SharedFile(url: url) }
        }
    }

    private func exportImage(_ a: Artifact) {
        exporting = true
        Task { @MainActor in
            let url = await ArtifactSnapshot.png(html: ArtifactRenderer.html(for: a), title: a.title)
            exporting = false
            if let url { share = SharedFile(url: url) }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        if let a = current {
            HStack(spacing: 14) {
                if a.canPreview {
                    Picker(tr("โหมด"), selection: $showCode) {
                        Text(tr("พรีวิว")).tag(false)
                        Text(tr("โค้ด")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 180)
                }
                Spacer()
                if versions.count > 1 {
                    Button {
                        index = max(0, index - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(index == 0)
                    Text("v\(index + 1)/\(versions.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        index = min(versions.count - 1, index + 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(index >= versions.count - 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private func codeView(_ a: Artifact) -> some View {
        ScrollView([.vertical, .horizontal]) {
            Text(SyntaxHighlighter.highlight(a.content, language: a.codeLanguage))
                .font(.system(size: 13, design: .monospaced))
                .lineSpacing(2)
                .textSelection(.enabled)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.codeBackground)
    }

    private func exportFile(_ a: Artifact) -> URL? {
        let safe = a.title.components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
            .joined()
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "-")
        let name = (safe.isEmpty ? "artifact" : safe) + "." + a.fileExtension
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let body = (a.type == "markdown" || a.type == "code") ? a.content : ArtifactRenderer.html(for: a)
        do {
            try body.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - List of artifacts in a chat

struct ArtifactListView: View {
    let messages: [ChatMessage]
    @Environment(\.dismiss) private var dismiss
    @State private var selected: ArtifactRef?

    var body: some View {
        let items = ArtifactParser.latest(in: messages)
        NavigationStack {
            List {
                if items.isEmpty {
                    Text(tr("ยังไม่มี Artifact ในแชตนี้"))
                        .foregroundStyle(Theme.textSecondary)
                }
                ForEach(items) { item in
                    Button {
                        selected = ArtifactRef(artifactID: item.artifact.id, content: item.artifact.content)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.artifact.icon)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.artifact.title)
                                    .foregroundStyle(Theme.textPrimary)
                                Text(item.versions > 1
                                     ? trf("%@ · %@ เวอร์ชัน", item.artifact.typeLabel, item.versions)
                                     : item.artifact.typeLabel)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Artifacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("เสร็จ")) { dismiss() }
                }
            }
        }
        .fullScreenCover(item: $selected) { ref in
            let versions = ArtifactParser.versions(of: ref.artifactID, in: messages)
            ArtifactViewer(versions: versions,
                           initialIndex: versions.lastIndex(where: { $0.content == ref.content }) ?? versions.count - 1)
        }
    }
}


// MARK: - Export a rendered artifact (PDF / image)

@MainActor
enum ArtifactSnapshot {
    private final class Loader: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { done?.resume(); done = nil }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { done?.resume(); done = nil }
    }

    /// Loads the page off-screen at phone width and waits for scripts (React, Mermaid) to draw.
    private static func render(_ html: String) async -> (WKWebView, Loader, UIWindow?) {
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 430, height: 900))
        let loader = Loader()
        web.navigationDelegate = loader
        // Must be in a window to lay out and run scripts reliably.
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        web.alpha = 0.01
        window?.addSubview(web)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loader.done = c
            web.loadHTMLString(html, baseURL: URL(string: "https://clay.local/"))
        }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        if let h = try? await web.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") as? CGFloat, h > 0 {
            web.frame.size.height = min(h, 20_000)
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return (web, loader, window)
    }

    private static func fileURL(_ title: String, _ ext: String) -> URL {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let name = String((safe.isEmpty ? "Clay" : safe).prefix(60))
        return FileManager.default.temporaryDirectory.appendingPathComponent(name + "." + ext)
    }

    static func pdf(html: String, title: String) async -> URL? {
        let (web, loader, _) = await render(html)
        defer { web.removeFromSuperview(); _ = loader }
        let config = WKPDFConfiguration()
        config.rect = CGRect(origin: .zero, size: web.scrollView.contentSize)
        guard let data = try? await web.pdf(configuration: config) else { return nil }
        let url = fileURL(title, "pdf")
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }

    static func png(html: String, title: String) async -> URL? {
        let (web, loader, _) = await render(html)
        defer { web.removeFromSuperview(); _ = loader }
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(origin: .zero, size: web.scrollView.contentSize)
        guard let image = try? await web.takeSnapshot(configuration: config), let data = image.pngData() else { return nil }
        let url = fileURL(title, "png")
        return (try? data.write(to: url, options: .atomic)) != nil ? url : nil
    }
}
