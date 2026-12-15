import SwiftUI
import UIKit

// MARK: - Block model

struct MDBlock: Identifiable {
    enum Kind {
        case heading(level: Int, text: String)
        case paragraph(String)
        case listItem(marker: String, text: String, indent: Int)
        case quote(String)
        case code(language: String, code: String)
        case table([[String]])
        case rule
    }
    let id: Int
    let kind: Kind
}

enum MarkdownParser {
    static func parse(_ text: String) -> [MDBlock] {
        var kinds: [MDBlock.Kind] = []
        var paragraph: [String] = []

        func flush() {
            if !paragraph.isEmpty {
                kinds.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph.removeAll()
            }
        }

        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code block (may be unclosed while streaming)
            if trimmed.hasPrefix("```") {
                flush()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { break }
                    codeLines.append(lines[i])
                    i += 1
                }
                kinds.append(.code(language: lang, code: codeLines.joined(separator: "\n")))
                i += 1
                continue
            }

            if trimmed.isEmpty {
                flush()
                i += 1
                continue
            }

            // Heading
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix(while: { $0 == "#" }).count
                let rest = trimmed.dropFirst(hashes)
                if hashes <= 6, rest.hasPrefix(" ") {
                    flush()
                    kinds.append(.heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flush()
                kinds.append(.rule)
                i += 1
                continue
            }

            // Block quote
            if trimmed.hasPrefix(">") {
                flush()
                var quoteLines: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    quoteLines.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                kinds.append(.quote(quoteLines.joined(separator: "\n")))
                continue
            }

            // Table
            if trimmed.hasPrefix("|") {
                flush()
                var rows: [[String]] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix("|") else { break }
                    var cells = t.split(separator: "|", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                    if cells.first == "" { cells.removeFirst() }
                    if cells.last == "" { cells.removeLast() }
                    let isSeparator = !cells.isEmpty && cells.allSatisfy { cell in
                        !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
                    }
                    if !isSeparator { rows.append(cells) }
                    i += 1
                }
                if !rows.isEmpty { kinds.append(.table(rows)) }
                continue
            }

            // List item
            let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            if let item = listItem(trimmed) {
                flush()
                kinds.append(.listItem(marker: item.marker, text: item.text, indent: min(leadingSpaces / 2, 4)))
                i += 1
                continue
            }

            paragraph.append(line)
            i += 1
        }
        flush()

        return kinds.enumerated().map { MDBlock(id: $0.offset, kind: $0.element) }
    }

    private static func listItem(_ s: String) -> (marker: String, text: String)? {
        for bullet in ["- ", "* ", "+ "] where s.hasPrefix(bullet) {
            var text = String(s.dropFirst(2))
            var marker = "•"
            if text.hasPrefix("[ ] ") { marker = "☐"; text = String(text.dropFirst(4)) }
            else if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") { marker = "☑︎"; text = String(text.dropFirst(4)) }
            return (marker, text)
        }
        let digits = s.prefix(while: { $0.isNumber })
        if !digits.isEmpty, digits.count <= 3 {
            let rest = s.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return ("\(digits).", String(rest.dropFirst(2)))
            }
        }
        return nil
    }

    static func inline(_ s: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: s, options: options)) ?? AttributedString(s)
    }
}

// MARK: - Views

struct MarkdownView: View {
    let text: String

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                blockView(block.kind)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ kind: MDBlock.Kind) -> some View {
        switch kind {
        case .heading(let level, let t):
            Text(MarkdownParser.inline(t))
                .font(headingFont(level))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, level <= 2 ? 6 : 2)
                .fixedSize(horizontal: false, vertical: true)

        case .paragraph(let t):
            Text(MarkdownParser.inline(t))
                .font(.body)
                .foregroundStyle(Theme.textPrimary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

        case .listItem(let marker, let t, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(marker)
                    .font(.body)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(minWidth: 14, alignment: .trailing)
                Text(MarkdownParser.inline(t))
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 18)

        case .quote(let t):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.divider)
                    .frame(width: 3)
                Text(MarkdownParser.inline(t))
                    .font(.body)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .code(let lang, let code):
            CodeBlockView(language: lang, code: code)

        case .table(let rows):
            TableBlockView(rows: rows)

        case .rule:
            Rectangle().fill(Theme.divider).frame(height: 1).padding(.vertical, 4)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title2.weight(.bold)
        case 2: return .title3.weight(.bold)
        case 3: return .headline
        default: return .subheadline.weight(.semibold)
        }
    }
}

struct TableBlockView: View {
    let rows: [[String]]

    /// Each column gets a fixed width (from its longest cell), so wrapped text grows the row instead of overlapping.
    private var columnWidths: [CGFloat] {
        let count = rows.map(\.count).max() ?? 0
        return (0..<count).map { c in
            let longest = rows.map { c < $0.count ? $0[c].count : 0 }.max() ?? 0
            return min(max(CGFloat(longest) * 7.5 + 24, 72), 240)
        }
    }

    var body: some View {
        let widths = columnWidths
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<widths.count, id: \.self) { c in
                            Text(MarkdownParser.inline(c < row.count ? row[c] : ""))
                                .font(rowIndex == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(width: widths[c], alignment: .topLeading)
                        }
                    }
                    .background(rowIndex == 0 ? Theme.codeHeader : Color.clear)
                    if rowIndex < rows.count - 1 {
                        Rectangle().fill(Theme.divider).frame(width: widths.reduce(0, +), height: 1)
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.divider, lineWidth: Theme.hairline))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct CodeBlockView: View {
    let language: String
    let code: String
    @State private var copied = false
    @State private var showPreview = false
    @State private var showRunner = false

    /// Python and JavaScript can run right here on the phone.
    private var runnable: CodeLanguage? {
        guard let lang = CodeLanguage(tag: language), lang != .html else { return nil }
        return lang
    }

    private var canPreview: Bool {
        let lang = language.lowercased()
        if ["html", "htm", "svg", "xml"].contains(lang) { return true }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html") || trimmed.hasPrefix("<svg")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language.lowercased())
                    .font(.caption2.monospaced())
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                if runnable != nil {
                    Button {
                        showRunner = true
                    } label: {
                        Label(tr("รัน"), systemImage: "play.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 10)
                }
                if canPreview {
                    Button {
                        showPreview = true
                    } label: {
                        Label(tr("พรีวิว"), systemImage: "play.rectangle")
                            .font(.caption)
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 10)
                }
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? tr("คัดลอกแล้ว") : tr("คัดลอก"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(SyntaxHighlighter.highlight(code, language: language))
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(2)
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                    .padding(.bottom, 14)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
        .background(Theme.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
        .sheet(isPresented: $showPreview) {
            PreviewSheet(code: code, language: language)
        }
        .sheet(isPresented: $showRunner) {
            CodePlaygroundView(initialCode: code, initialLanguage: runnable, isSheet: true)
        }
    }
}

// MARK: - Very small syntax highlighter

enum SyntaxHighlighter {
    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    static let keywordColor = color(0xA626A4, 0xC678DD)
    static let stringColor = color(0x50A14F, 0x98C379)
    static let commentColor = color(0x8A877E, 0x7F848E)
    static let numberColor = color(0xC18401, 0xD19A66)
    static let plainColor = Theme.textPrimary

    static let keywords: Set<String> = [
        "func", "let", "var", "if", "else", "for", "while", "return", "import", "class", "struct", "enum",
        "switch", "case", "default", "break", "continue", "in", "guard", "self", "Self", "true", "false",
        "nil", "null", "None", "True", "False", "def", "async", "await", "try", "catch", "throw", "throws",
        "function", "const", "new", "public", "private", "protocol", "extension", "static", "final",
        "from", "as", "is", "not", "and", "or", "lambda", "with", "yield", "export", "interface", "type",
        "package", "fn", "pub", "impl", "use", "mut", "match", "int", "float", "double", "string", "bool",
        "void", "char", "long", "elif", "except", "finally", "raise", "pass", "this", "super", "extends",
        "implements", "do", "echo", "then", "fi", "done", "select", "where", "insert", "update", "delete",
        "create", "table", "SELECT", "FROM", "WHERE", "INSERT", "UPDATE", "DELETE", "CREATE", "TABLE",
        "JOIN", "ON", "AND", "OR", "NOT", "INTO", "VALUES", "ORDER", "BY", "GROUP", "LIMIT"
    ]

    private static let hashCommentLanguages: Set<String> = [
        "python", "py", "bash", "sh", "shell", "zsh", "ruby", "rb", "yaml", "yml", "toml", "r", "perl", "dockerfile", "makefile"
    ]

    static func highlight(_ code: String, language: String) -> AttributedString {
        // Keep it cheap for very long blocks.
        guard code.count < 20000 else {
            var plain = AttributedString(code)
            plain.foregroundColor = plainColor
            return plain
        }

        let hashComments = hashCommentLanguages.contains(language.lowercased())
        let lang = language.lowercased()
        let lineComment: String
        if hashComments {
            lineComment = "(#[^\\n]*)"
        } else if lang == "sql" || lang == "lua" {
            lineComment = "(--[^\\n]*)"
        } else {
            lineComment = "(//[^\\n]*)"
        }
        let pattern = [
            "(/\\*[\\s\\S]*?\\*/)",                         // 1 block comment
            lineComment,                                    // 2 line comment
            "(\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|`[^`]*`)", // 3 strings
            "(\\b\\d+(?:\\.\\d+)?\\b)",                     // 4 numbers
            "(\\b[A-Za-z_][A-Za-z0-9_]*\\b)"                // 5 words
        ].joined(separator: "|")

        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return AttributedString(code)
        }

        let ns = code as NSString
        var result = AttributedString()
        var cursor = 0

        func append(_ s: String, _ c: Color) {
            var piece = AttributedString(s)
            piece.foregroundColor = c
            result.append(piece)
        }

        for match in regex.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > cursor {
                append(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)), plainColor)
            }
            let token = ns.substring(with: match.range)
            let c: Color
            if match.range(at: 1).location != NSNotFound || match.range(at: 2).location != NSNotFound {
                c = commentColor
            } else if match.range(at: 3).location != NSNotFound {
                c = stringColor
            } else if match.range(at: 4).location != NSNotFound {
                c = numberColor
            } else if keywords.contains(token) {
                c = keywordColor
            } else {
                c = plainColor
            }
            append(token, c)
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            append(ns.substring(from: cursor), plainColor)
        }
        return result
    }
}
