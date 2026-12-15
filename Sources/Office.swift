import Foundation
import SwiftUI
import QuickLook

// Real Excel, Word and PowerPoint files, written on the phone (no server, no libraries).
// The AI writes <file name="x.xlsx|docx|pptx"> with simple text content; we turn it into Office XML.

enum OfficeFormat: String {
    case xlsx, docx, pptx

    init?(fileName: String) {
        self.init(rawValue: (fileName as NSString).pathExtension.lowercased())
    }

    var label: String {
        switch self {
        case .xlsx: return "Excel"
        case .docx: return "Word"
        case .pptx: return "PowerPoint"
        }
    }

    var icon: String {
        switch self {
        case .xlsx: return "tablecells"
        case .docx: return "doc.richtext"
        case .pptx: return "rectangle.on.rectangle.angled"
        }
    }
}

enum OfficeExporter {
    /// Builds the file in the temporary folder and returns its URL.
    static func make(name: String, content: String) -> URL? {
        guard let format = OfficeFormat(fileName: name) else { return nil }
        let data: Data
        switch format {
        case .xlsx: data = XLSXWriter.build(content)
        case .docx: data = DOCXWriter.build(content)
        case .pptx: data = PPTXWriter.build(content)
        }
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe.isEmpty ? "Clay." + format.rawValue : safe)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - XML helpers

enum XML {
    static func esc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for u in s.unicodeScalars {
            switch u {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                // XML 1.0 forbids most control characters.
                if u.value < 0x20 && u != "\t" && u != "\n" && u != "\r" { continue }
                if u.value == 0xFFFE || u.value == 0xFFFF { continue }
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    static let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
}

// MARK: - ZIP (stored, no compression)

struct ZipWriter {
    private var data = Data()
    private var central = Data()
    private var count: UInt16 = 0

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in d { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    private static func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8)]) }
    private static func le32(_ v: UInt32) -> Data {
        Data([UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8(v >> 24)])
    }

    mutating func add(_ path: String, _ text: String) { add(path, Data(text.utf8)) }

    mutating func add(_ path: String, _ body: Data) {
        let name = Data(path.utf8)
        let crc = Self.crc32(body)
        let size = UInt32(body.count)
        let offset = UInt32(data.count)
        let time: UInt16 = 0, date: UInt16 = (46 << 9) | (1 << 5) | 1   // 2026-01-01
        let flags: UInt16 = 0x0800                                     // UTF-8 names

        var local = Data()
        local += Self.le32(0x04034b50); local += Self.le16(20); local += Self.le16(flags); local += Self.le16(0)
        local += Self.le16(time); local += Self.le16(date); local += Self.le32(crc)
        local += Self.le32(size); local += Self.le32(size)
        local += Self.le16(UInt16(name.count)); local += Self.le16(0)
        local += name
        data += local
        data += body

        var c = Data()
        c += Self.le32(0x02014b50); c += Self.le16(20); c += Self.le16(20); c += Self.le16(flags); c += Self.le16(0)
        c += Self.le16(time); c += Self.le16(date); c += Self.le32(crc)
        c += Self.le32(size); c += Self.le32(size)
        c += Self.le16(UInt16(name.count)); c += Self.le16(0); c += Self.le16(0)
        c += Self.le16(0); c += Self.le16(0); c += Self.le32(0)
        c += Self.le32(offset)
        c += name
        central += c
        count += 1
    }

    func finish() -> Data {
        var out = data
        let cdOffset = UInt32(out.count)
        out += central
        out += Self.le32(0x06054b50); out += Self.le16(0); out += Self.le16(0)
        out += Self.le16(count); out += Self.le16(count)
        out += Self.le32(UInt32(central.count)); out += Self.le32(cdOffset)
        out += Self.le16(0)
        return out
    }
}

// MARK: - Inline Markdown (bold, italic, code, links)

struct InlineRun {
    var text: String
    var bold = false
    var italic = false
    var code = false
}

enum InlineMarkdown {
    static func runs(_ s: String) -> [InlineRun] {
        var out: [InlineRun] = []
        var buf = ""
        var bold = false, italic = false
        let chars = Array(s)
        var i = 0
        func flush() {
            if !buf.isEmpty { out.append(InlineRun(text: buf, bold: bold, italic: italic)); buf = "" }
        }
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count, "*_`[]\\".contains(chars[i + 1]) {
                buf.append(chars[i + 1]); i += 2; continue
            }
            if c == "`", let end = chars[(i + 1)...].firstIndex(of: "`") {
                flush()
                out.append(InlineRun(text: String(chars[(i + 1)..<end]), bold: bold, italic: italic, code: true))
                i = end + 1; continue
            }
            if (c == "*" || c == "_"), i + 1 < chars.count, chars[i + 1] == c {
                flush(); bold.toggle(); i += 2; continue
            }
            if c == "*" || (c == "_" && (i == 0 || chars[i - 1] == " " || italic)) {
                flush(); italic.toggle(); i += 1; continue
            }
            if c == "[", let close = chars[i...].firstIndex(of: "]"), close + 1 < chars.count, chars[close + 1] == "(",
               let paren = chars[(close + 1)...].firstIndex(of: ")") {
                buf += String(chars[(i + 1)..<close])
                let url = String(chars[(close + 2)..<paren])
                if !url.isEmpty { buf += " (" + url + ")" }
                i = paren + 1; continue
            }
            buf.append(c); i += 1
        }
        flush()
        return out
    }

    static func plain(_ s: String) -> String { runs(s).map(\.text).joined() }
}

// MARK: - Excel

enum XLSXWriter {
    struct Sheet { var name: String; var rows: [[Any]] }

    /// Content: JSON {"sheets":[{"name":"…","rows":[[…],…]}]} or {"rows":[…]}, or CSV / Markdown table.
    static func parse(_ content: String) -> [Sheet] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) {
            var list: [[String: Any]] = []
            if let d = obj as? [String: Any] {
                if let s = d["sheets"] as? [[String: Any]] { list = s } else if d["rows"] != nil { list = [d] }
            } else if let arr = obj as? [[String: Any]] {
                list = arr
            } else if let rows = obj as? [[Any]] {
                list = [["name": "Sheet1", "rows": rows]]
            }
            let sheets = list.enumerated().map { n, d in
                Sheet(name: d["name"] as? String ?? "Sheet\(n + 1)", rows: (d["rows"] as? [[Any]]) ?? [])
            }.filter { !$0.rows.isEmpty }
            if !sheets.isEmpty { return sheets }
        }
        // Markdown table
        let lines = trimmed.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.first?.hasPrefix("|") == true {
            let rows: [[Any]] = lines.filter { $0.hasPrefix("|") && !isSeparator($0) }.map { line in
                splitPipes(line).map { InlineMarkdown.plain($0) as Any }
            }
            return [Sheet(name: "Sheet1", rows: rows)]
        }
        return [Sheet(name: "Sheet1", rows: CSV.parse(trimmed).map { $0.map { $0 as Any } })]
    }

    static func isSeparator(_ line: String) -> Bool {
        let inner = line.replacingOccurrences(of: "|", with: "").trimmingCharacters(in: .whitespaces)
        return !inner.isEmpty && inner.allSatisfy { "-: ".contains($0) }
    }

    static func splitPipes(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func column(_ n: Int) -> String {
        var n = n + 1, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
        return s
    }

    /// A number written as text ("1500", "-3.25") becomes a real number; "0812…" stays text.
    static func number(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count < 16 else { return nil }
        let digits = t.hasPrefix("-") ? String(t.dropFirst()) : t
        guard let first = digits.first, first.isNumber else { return nil }
        if digits.count > 1 && first == "0" && !digits.hasPrefix("0.") { return nil }
        guard digits.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              digits.filter({ $0 == "." }).count <= 1, Double(t) != nil else { return nil }
        return t
    }

    static func cellXML(_ value: Any, ref: String, header: Bool) -> (xml: String, width: Int) {
        let style = header ? " s=\"1\"" : ""
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            let s = n.stringValue
            return ("<c r=\"\(ref)\"\(style)><v>\(s)</v></c>", s.count)
        }
        if let b = value as? Bool {
            return ("<c r=\"\(ref)\"\(style) t=\"b\"><v>\(b ? 1 : 0)</v></c>", 5)
        }
        if value is NSNull { return ("", 0) }
        let text = (value as? String) ?? "\(value)"
        if text.isEmpty { return ("", 0) }
        if !header, text.hasPrefix("="), text.count > 1 {
            return ("<c r=\"\(ref)\"\(style)><f>\(XML.esc(String(text.dropFirst())))</f></c>", 10)
        }
        if !header, let num = number(text) {
            return ("<c r=\"\(ref)\"\(style)><v>\(num)</v></c>", num.count)
        }
        return ("<c r=\"\(ref)\"\(style) t=\"inlineStr\"><is><t xml:space=\"preserve\">\(XML.esc(text))</t></is></c>", text.count)
    }

    static func sheetXML(_ sheet: Sheet) -> String {
        var widths: [Int: Int] = [:]
        var rowsXML = ""
        for (r, row) in sheet.rows.enumerated() {
            var cells = ""
            for (c, value) in row.enumerated() {
                let (xml, w) = cellXML(value, ref: column(c) + "\(r + 1)", header: r == 0)
                cells += xml
                widths[c] = max(widths[c] ?? 0, w)
            }
            rowsXML += "<row r=\"\(r + 1)\">\(cells)</row>"
        }
        var cols = ""
        if !widths.isEmpty {
            cols = "<cols>" + widths.keys.sorted().map { c in
                let w = min(max(Double(widths[c] ?? 8) * 1.15 + 2, 8), 60)
                return "<col min=\"\(c + 1)\" max=\"\(c + 1)\" width=\"\(String(format: "%.1f", w))\" customWidth=\"1\"/>"
            }.joined() + "</cols>"
        }
        let freeze = sheet.rows.count > 1
            ? "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>"
            : "<sheetViews><sheetView workbookViewId=\"0\"/></sheetViews>"
        return XML.header + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
            + freeze + cols + "<sheetData>" + rowsXML + "</sheetData></worksheet>"
    }

    static func cleanNames(_ sheets: [Sheet]) -> [String] {
        var used = Set<String>()
        return sheets.enumerated().map { n, s in
            var name = s.name.filter { !"[]:*?/\\".contains($0) }.trimmingCharacters(in: .whitespaces)
            if name.isEmpty { name = "Sheet\(n + 1)" }
            name = String(name.prefix(31))
            var unique = name, k = 2
            while used.contains(unique.lowercased()) { unique = String(name.prefix(28)) + " \(k)"; k += 1 }
            used.insert(unique.lowercased())
            return unique
        }
    }

    static func build(_ content: String) -> Data {
        var sheets = parse(content)
        if sheets.isEmpty { sheets = [Sheet(name: "Sheet1", rows: [[content]])] }
        let names = cleanNames(sheets)
        var zip = ZipWriter()
        let overrides = sheets.indices.map {
            "<Override PartName=\"/xl/worksheets/sheet\($0 + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }.joined()
        zip.add("[Content_Types].xml", XML.header + """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\(overrides)</Types>
        """)
        zip.add("_rels/.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
        """)
        let sheetList = names.enumerated().map { "<sheet name=\"\(XML.esc($0.element))\" sheetId=\"\($0.offset + 1)\" r:id=\"rId\($0.offset + 1)\"/>" }.joined()
        zip.add("xl/workbook.xml", XML.header + """
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>\(sheetList)</sheets></workbook>
        """)
        let rels = sheets.indices.map {
            "<Relationship Id=\"rId\($0 + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0 + 1).xml\"/>"
        }.joined() + "<Relationship Id=\"rId\(sheets.count + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        zip.add("xl/_rels/workbook.xml.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(rels)</Relationships>
        """)
        zip.add("xl/styles.xml", XML.header + styles)
        for (n, s) in sheets.enumerated() { zip.add("xl/worksheets/sheet\(n + 1).xml", sheetXML(s)) }
        return zip.finish()
    }

    static let styles = """
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/><family val="2"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/><family val="2"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFC96442"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
    """
}

enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        let delimiter: Character = (text.components(separatedBy: "\n").first ?? "").contains("\t") ? "\t" : ","
        var chars = Array(text)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" && field.isEmpty {
                quoted = true
            } else if c == delimiter {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r\n" {
                row.append(field); field = ""
                rows.append(row); row = []
            } else if c != "\r" {
                field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }
}

// MARK: - Word

enum DOCXWriter {
    private enum Block {
        case heading(Int, String)
        case paragraph(String)
        case bullet(Int, String)
        case numbered(Int, String, Int)   // level, text, list number
        case quote(String)
        case code([String])
        case table([[String]])
        case rule
    }

    private static func parse(_ md: String) -> [Block] {
        var blocks: [Block] = []
        var para: [String] = []
        var listID = 0
        var inNumbered = false
        let lines = md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        func flushPara() {
            if !para.isEmpty { blocks.append(.paragraph(para.joined(separator: " "))); para = [] }
        }
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " }.count + raw.prefix { $0 == "\t" }.count * 4
            if line.hasPrefix("```") {
                flushPara()
                var code: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") { code.append(lines[i]); i += 1 }
                blocks.append(.code(code)); i += 1; inNumbered = false; continue
            }
            if line.isEmpty { flushPara(); i += 1; continue }
            if line.hasPrefix("|") {
                flushPara()
                var rows: [[String]] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if !XLSXWriter.isSeparator(l) { rows.append(XLSXWriter.splitPipes(l)) }
                    i += 1
                }
                blocks.append(.table(rows)); inNumbered = false; continue
            }
            if let level = headingLevel(line) {
                flushPara(); inNumbered = false
                blocks.append(.heading(level, String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
                i += 1; continue
            }
            if line == "---" || line == "***" || line == "___" { flushPara(); blocks.append(.rule); i += 1; continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") || line.hasPrefix("• ") {
                flushPara()
                if indent == 0 { inNumbered = false }
                blocks.append(.bullet(min(indent / 2, 3), String(line.dropFirst(2))))
                i += 1; continue
            }
            if let item = numberedItem(line) {
                let (n, rest) = item
                flushPara()
                if !inNumbered || (n == 1 && indent == 0) { listID += 1; inNumbered = true }
                blocks.append(.numbered(min(indent / 3, 3), rest, listID))
                i += 1; continue
            }
            if line.hasPrefix(">") {
                flushPara(); blocks.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
                i += 1; continue
            }
            inNumbered = false
            para.append(line)
            i += 1
        }
        flushPara()
        return blocks
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard hashes >= 1 && hashes <= 6, line.dropFirst(hashes).first == " " else { return nil }
        return min(hashes, 3)
    }

    private static func numberedItem(_ line: String) -> (Int, String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3, let n = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (n, String(rest.dropFirst(2)))
    }

    private static func runsXML(_ text: String, bold: Bool = false) -> String {
        InlineMarkdown.runs(text).map { r in
            var pr = ""
            if r.bold || bold { pr += "<w:b/><w:bCs/>" }
            if r.italic { pr += "<w:i/><w:iCs/>" }
            if r.code { pr += "<w:rFonts w:ascii=\"Menlo\" w:hAnsi=\"Menlo\" w:cs=\"Menlo\"/><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F2F2F2\"/>" }
            return "<w:r>" + (pr.isEmpty ? "" : "<w:rPr>\(pr)</w:rPr>") + "<w:t xml:space=\"preserve\">\(XML.esc(r.text))</w:t></w:r>"
        }.joined()
    }

    private static func p(_ style: String?, _ inner: String, extra: String = "") -> String {
        let ppr = (style.map { "<w:pStyle w:val=\"\($0)\"/>" } ?? "") + extra
        return "<w:p>" + (ppr.isEmpty ? "" : "<w:pPr>\(ppr)</w:pPr>") + inner + "</w:p>"
    }

    static func build(_ md: String) -> Data {
        let blocks = parse(md)
        var body = ""
        var numberedLists = Set<Int>()
        for b in blocks {
            switch b {
            case .heading(let l, let t):
                body += p("Heading\(l)", runsXML(t))
            case .paragraph(let t):
                body += p(nil, runsXML(t))
            case .bullet(let l, let t):
                body += p("ListParagraph", runsXML(t), extra: "<w:numPr><w:ilvl w:val=\"\(l)\"/><w:numId w:val=\"1\"/></w:numPr>")
            case .numbered(let l, let t, let id):
                numberedLists.insert(id)
                body += p("ListParagraph", runsXML(t), extra: "<w:numPr><w:ilvl w:val=\"\(l)\"/><w:numId w:val=\"\(id + 1)\"/></w:numPr>")
            case .quote(let t):
                body += p("Quote", runsXML(t))
            case .code(let lines):
                for l in lines.isEmpty ? [""] : lines {
                    body += p("Code", "<w:r><w:t xml:space=\"preserve\">\(XML.esc(l))</w:t></w:r>")
                }
            case .rule:
                body += p(nil, "", extra: "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"BFBFBF\"/></w:pBdr>")
            case .table(let rows):
                guard !rows.isEmpty else { continue }
                let cols = rows.map(\.count).max() ?? 1
                let grid = String(repeating: "<w:gridCol w:w=\"\(9000 / max(cols, 1))\"/>", count: cols)
                var t = "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/><w:tblW w:w=\"5000\" w:type=\"pct\"/></w:tblPr><w:tblGrid>\(grid)</w:tblGrid>"
                for (r, row) in rows.enumerated() {
                    t += "<w:tr>"
                    for c in 0..<cols {
                        let text = c < row.count ? row[c] : ""
                        let shade = r == 0 ? "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F3E7E1\"/>" : ""
                        t += "<w:tc><w:tcPr><w:tcW w:w=\"\(9000 / max(cols, 1))\" w:type=\"dxa\"/>\(shade)</w:tcPr>"
                            + p(nil, runsXML(text, bold: r == 0), extra: "<w:spacing w:before=\"40\" w:after=\"40\"/>") + "</w:tc>"
                    }
                    t += "</w:tr>"
                }
                body += t + "</w:tbl>" + p(nil, "")
            }
        }
        if body.isEmpty { body = p(nil, runsXML(md)) }

        let document = XML.header + """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1300" w:bottom="1440" w:left="1300" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr></w:body></w:document>
        """

        var nums = "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
        for id in numberedLists.sorted() {
            nums += "<w:num w:numId=\"\(id + 1)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"1\"/></w:lvlOverride></w:num>"
        }
        let bulletLevels = (0..<4).map { l in
            "<w:lvl w:ilvl=\"\(l)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"\(["•", "◦", "▪", "•"][l])\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(720 + 360 * l)\" w:hanging=\"360\"/></w:pPr></w:lvl>"
        }.joined()
        let numberLevels = (0..<4).map { l in
            "<w:lvl w:ilvl=\"\(l)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(["decimal", "lowerLetter", "lowerRoman", "decimal"][l])\"/><w:lvlText w:val=\"%\(l + 1).\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(720 + 360 * l)\" w:hanging=\"360\"/></w:pPr></w:lvl>"
        }.joined()
        let numbering = XML.header + """
        <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:abstractNum w:abstractNumId="0"><w:multiLevelType w:val="hybridMultilevel"/>\(bulletLevels)</w:abstractNum><w:abstractNum w:abstractNumId="1"><w:multiLevelType w:val="hybridMultilevel"/>\(numberLevels)</w:abstractNum>\(nums)</w:numbering>
        """

        var zip = ZipWriter()
        zip.add("[Content_Types].xml", XML.header + """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/></Types>
        """)
        zip.add("_rels/.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """)
        zip.add("word/_rels/document.xml.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/></Relationships>
        """)
        zip.add("word/document.xml", document)
        zip.add("word/styles.xml", XML.header + styles)
        zip.add("word/numbering.xml", numbering)
        return zip.finish()
    }

    static let styles = """
    <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:eastAsia="Calibri" w:cs="Tahoma"/><w:sz w:val="22"/><w:szCs w:val="24"/><w:lang w:val="en-US" w:bidi="th-TH"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style><w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before="360" w:after="120"/><w:outlineLvl w:val="0"/></w:pPr><w:rPr><w:b/><w:bCs/><w:color w:val="1F2A44"/><w:sz w:val="36"/><w:szCs w:val="40"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before="280" w:after="100"/><w:outlineLvl w:val="1"/></w:pPr><w:rPr><w:b/><w:bCs/><w:color w:val="C96442"/><w:sz w:val="30"/><w:szCs w:val="32"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Heading3"><w:name w:val="heading 3"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before="200" w:after="80"/><w:outlineLvl w:val="2"/></w:pPr><w:rPr><w:b/><w:bCs/><w:color w:val="333333"/><w:sz w:val="26"/><w:szCs w:val="28"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:spacing w:after="60"/><w:ind w:left="720"/><w:contextualSpacing/></w:pPr></w:style><w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:next w:val="Normal"/><w:qFormat/><w:pPr><w:pBdr><w:left w:val="single" w:sz="18" w:space="8" w:color="C96442"/></w:pBdr><w:ind w:left="360"/></w:pPr><w:rPr><w:i/><w:iCs/><w:color w:val="555555"/></w:rPr></w:style><w:style w:type="paragraph" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="F5F5F5"/><w:spacing w:after="0" w:line="240" w:lineRule="auto"/></w:pPr><w:rPr><w:rFonts w:ascii="Menlo" w:hAnsi="Menlo" w:cs="Menlo"/><w:sz w:val="18"/><w:szCs w:val="18"/></w:rPr></w:style><w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style><w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/><w:tblPr><w:tblBorders><w:top w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:left w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:bottom w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:right w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:insideH w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/><w:insideV w:val="single" w:sz="4" w:space="0" w:color="BFBFBF"/></w:tblBorders></w:tblPr></w:style></w:styles>
    """
}

// MARK: - PowerPoint

enum PPTXWriter {
    struct Item { var level: Int; var text: String; var bullet: Bool }
    struct Slide { var title: String; var items: [Item] }

    /// Markdown slides separated by a line with only "---".
    static func parse(_ md: String) -> [Slide] {
        var slides: [Slide] = []
        var current = Slide(title: "", items: [])
        func push() {
            if !current.title.isEmpty || !current.items.isEmpty { slides.append(current) }
            current = Slide(title: "", items: [])
        }
        for raw in md.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " }.count + raw.prefix { $0 == "\t" }.count * 2
            if line == "---" || line == "***" { push(); continue }
            if line.isEmpty || line.hasPrefix("```") { continue }
            if line.hasPrefix("#") {
                let t = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if current.title.isEmpty { current.title = t } else {
                    // A second heading on one slide starts a new slide.
                    push(); current.title = t
                }
                continue
            }
            if line.hasPrefix("|") {
                if XLSXWriter.isSeparator(line) { continue }
                current.items.append(Item(level: 0, text: XLSXWriter.splitPipes(line).joined(separator: "  ·  "), bullet: true))
                continue
            }
            if line.lowercased().hasPrefix("notes:") || line.lowercased().hasPrefix("note:") { continue }
            for prefix in ["- ", "* ", "+ ", "• "] where line.hasPrefix(prefix) {
                current.items.append(Item(level: min(indent / 2, 2), text: String(line.dropFirst(2)), bullet: true))
                break
            }
            if ["- ", "* ", "+ ", "• "].contains(where: { line.hasPrefix($0) }) { continue }
            let digits = line.prefix { $0.isNumber }
            if !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") {
                current.items.append(Item(level: min(indent / 2, 2), text: line, bullet: false))
                continue
            }
            current.items.append(Item(level: 0, text: line, bullet: false))
        }
        push()
        return slides
    }

    static let ns = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    static let groupHeader = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"

    static let W = 12192000, H = 6858000
    static let navy = "1F2A44", clay = "C96442", ink = "2B2B2B", gray = "8A8A8A"

    private static func runXML(_ r: InlineRun, size: Int, color: String, bold: Bool = false) -> String {
        let b = (bold || r.bold) ? " b=\"1\"" : ""
        let i = r.italic ? " i=\"1\"" : ""
        let face = r.code ? "Menlo" : "Calibri"
        return "<a:r><a:rPr lang=\"en-US\" sz=\"\(size)\"\(b)\(i) dirty=\"0\"><a:solidFill><a:srgbClr val=\"\(color)\"/></a:solidFill><a:latin typeface=\"\(face)\"/><a:cs typeface=\"Tahoma\"/></a:rPr><a:t>\(XML.esc(r.text))</a:t></a:r>"
    }

    private static func textBox(id: Int, name: String, x: Int, y: Int, w: Int, h: Int, anchor: String = "t", paragraphs: String) -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name)\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap=\"square\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"\(anchor)\"><a:normAutofit/></a:bodyPr><a:lstStyle/>\(paragraphs)</p:txBody></p:sp>"
    }

    private static func rect(id: Int, x: Int, y: Int, w: Int, h: Int, color: String) -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"Accent \(id)\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val=\"\(color)\"/></a:solidFill><a:ln><a:noFill/></a:ln></p:spPr></p:sp>"
    }

    private static func para(_ text: String, size: Int, color: String, bold: Bool = false, align: String = "l", pPr: String = "") -> String {
        let runs = InlineMarkdown.runs(text).map { runXML($0, size: size, color: color, bold: bold) }.joined()
        return "<a:p><a:pPr algn=\"\(align)\">\(pPr)</a:pPr>\(runs.isEmpty ? "" : runs)<a:endParaRPr lang=\"en-US\" sz=\"\(size)\" dirty=\"0\"/></a:p>"
    }

    private static func slideXML(_ s: Slide, index: Int, total: Int, isCover: Bool) -> String {
        var shapes = ""
        let bg: String
        if isCover {
            bg = navy
            shapes += rect(id: 2, x: 838200, y: 2286000, w: 914400, h: 76200, color: clay)
            shapes += textBox(id: 3, name: "Title", x: 838200, y: 2514600, w: W - 1676400, h: 1600200, anchor: "t",
                              paragraphs: para(s.title.isEmpty ? " " : s.title, size: 4400, color: "FFFFFF", bold: true))
            let sub = s.items.map { InlineMarkdown.plain($0.text) }.joined(separator: "\n")
            if !sub.isEmpty {
                let ps = sub.components(separatedBy: "\n").map { para($0, size: 2000, color: "D9DDE6") }.joined()
                shapes += textBox(id: 4, name: "Subtitle", x: 838200, y: 4191000, w: W - 1676400, h: 1219200, paragraphs: ps)
            }
        } else {
            bg = "FFFFFF"
            shapes += rect(id: 2, x: 0, y: 0, w: W, h: 91440, color: clay)
            shapes += textBox(id: 3, name: "Title", x: 685800, y: 457200, w: W - 1371600, h: 914400, anchor: "b",
                              paragraphs: para(s.title.isEmpty ? " " : s.title, size: 3200, color: navy, bold: true))
            shapes += rect(id: 4, x: 685800, y: 1463040, w: 685800, h: 45720, color: clay)
            let count = s.items.count
            let longest = s.items.map { $0.text.count }.max() ?? 0
            var size = count <= 4 ? 2400 : (count <= 6 ? 2000 : (count <= 9 ? 1700 : 1400))
            if longest > 120 { size = min(size, 1600) }
            let body = s.items.map { item -> String in
                let lvlSize = item.level == 0 ? size : max(size - 300, 1200)
                let spacing = "<a:spcBef><a:spcPts val=\"\(item.level == 0 ? 900 : 300)\"/></a:spcBef>"
                if item.bullet {
                    let mar = 342900 + item.level * 457200
                    let char = item.level == 0 ? "•" : "–"
                    let pPr = "\(spacing)<a:buClr><a:srgbClr val=\"\(clay)\"/></a:buClr><a:buFont typeface=\"Arial\"/><a:buChar char=\"\(char)\"/>"
                    let runs = InlineMarkdown.runs(item.text).map { runXML($0, size: lvlSize, color: ink) }.joined()
                    return "<a:p><a:pPr marL=\"\(mar)\" indent=\"-342900\">\(pPr)</a:pPr>\(runs)<a:endParaRPr lang=\"en-US\" sz=\"\(lvlSize)\" dirty=\"0\"/></a:p>"
                }
                return para(item.text, size: lvlSize, color: ink, pPr: spacing + "<a:buNone/>")
            }.joined()
            if !body.isEmpty {
                shapes += textBox(id: 5, name: "Content", x: 685800, y: 1737360, w: W - 1371600, h: H - 1737360 - 685800, paragraphs: body)
            }
            shapes += textBox(id: 6, name: "Slide number", x: W - 1600200, y: H - 548640, w: 914400, h: 274320,
                              paragraphs: para("\(index + 1) / \(total)", size: 1100, color: gray, align: "r"))
        }
        return XML.header + "<p:sld \(ns)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"\(bg)\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg><p:spTree>\(groupHeader)\(shapes)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>"
    }

    static func build(_ md: String) -> Data {
        var slides = parse(md)
        if slides.isEmpty { slides = [Slide(title: "Clay", items: [Item(level: 0, text: md, bullet: false)])] }
        // The first slide is a cover when it has a title and no bullet points.
        let firstIsCover = !(slides.first?.items.contains { $0.bullet } ?? true) && (slides.first?.items.count ?? 0) <= 3

        var zip = ZipWriter()
        let slideOverrides = slides.indices.map {
            "<Override PartName=\"/ppt/slides/slide\($0 + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>"
        }.joined()
        zip.add("[Content_Types].xml", XML.header + """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/><Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/><Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/><Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/><Override PartName="/ppt/presProps.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presProps+xml"/><Override PartName="/ppt/tableStyles.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.tableStyles+xml"/>\(slideOverrides)</Types>
        """)
        zip.add("_rels/.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/></Relationships>
        """)
        let n = slides.count
        let sldIds = slides.indices.map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId\($0 + 2)\"/>" }.joined()
        zip.add("ppt/presentation.xml", XML.header + """
        <p:presentation \(ns) saveSubsetFonts="1"><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst>\(sldIds)</p:sldIdLst><p:sldSz cx="\(W)" cy="\(H)"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>
        """)
        let slideRels = slides.indices.map {
            "<Relationship Id=\"rId\($0 + 2)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\($0 + 1).xml\"/>"
        }.joined()
        zip.add("ppt/_rels/presentation.xml.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>\(slideRels)<Relationship Id="rId\(n + 2)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/><Relationship Id="rId\(n + 3)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/presProps" Target="presProps.xml"/><Relationship Id="rId\(n + 4)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/tableStyles" Target="tableStyles.xml"/></Relationships>
        """)
        zip.add("ppt/presProps.xml", XML.header + "<p:presentationPr \(ns)/>")
        zip.add("ppt/tableStyles.xml", XML.header + "<a:tblStyleLst xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" def=\"{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}\"/>")
        zip.add("ppt/slideMasters/slideMaster1.xml", XML.header + """
        <p:sldMaster \(ns)><p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg><p:spTree>\(groupHeader)</p:spTree></p:cSld><p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>
        """)
        zip.add("ppt/slideMasters/_rels/slideMaster1.xml.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/></Relationships>
        """)
        zip.add("ppt/slideLayouts/slideLayout1.xml", XML.header + """
        <p:sldLayout \(ns) type="blank" preserve="1"><p:cSld name="Blank"><p:spTree>\(groupHeader)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
        """)
        zip.add("ppt/slideLayouts/_rels/slideLayout1.xml.rels", XML.header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/></Relationships>
        """)
        zip.add("ppt/theme/theme1.xml", XML.header + theme)
        for (i, s) in slides.enumerated() {
            zip.add("ppt/slides/slide\(i + 1).xml", slideXML(s, index: i, total: n, isCover: i == 0 && firstIsCover))
            zip.add("ppt/slides/_rels/slide\(i + 1).xml.rels", XML.header + """
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/></Relationships>
            """)
        }
        return zip.finish()
    }

    static let theme = """
    <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Clay"><a:themeElements><a:clrScheme name="Clay"><a:dk1><a:srgbClr val="1F1F1F"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="1F2A44"/></a:dk2><a:lt2><a:srgbClr val="F4F1EC"/></a:lt2><a:accent1><a:srgbClr val="C96442"/></a:accent1><a:accent2><a:srgbClr val="1F2A44"/></a:accent2><a:accent3><a:srgbClr val="6B8F71"/></a:accent3><a:accent4><a:srgbClr val="D9A441"/></a:accent4><a:accent5><a:srgbClr val="5B7DB1"/></a:accent5><a:accent6><a:srgbClr val="8A6FB0"/></a:accent6><a:hlink><a:srgbClr val="5B7DB1"/></a:hlink><a:folHlink><a:srgbClr val="8A6FB0"/></a:folHlink></a:clrScheme><a:fontScheme name="Clay"><a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface="Tahoma"/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface="Tahoma"/></a:minorFont></a:fontScheme><a:fmtScheme name="Clay"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>
    """
}

// MARK: - Preview (Quick Look shows Word, Excel and PowerPoint files natively)

struct QuickLookSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UINavigationController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        ql.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in
            ql.dismiss(animated: true)
        })
        return UINavigationController(rootViewController: ql)
    }

    func updateUIViewController(_ vc: UINavigationController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
