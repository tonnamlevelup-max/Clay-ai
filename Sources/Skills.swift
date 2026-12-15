import Compression
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model

/// A reusable set of instructions, like a SKILL.md, that can be called with /command or picked automatically.
struct Skill: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var command: String
    var emoji: String = "🧩"
    var summary: String
    var instructions: String
    var files: [FileAttachment] = []
    var isBuiltIn: Bool = false
    var isEnabled: Bool = true

    /// Command without spaces or slash, lowercased (e.g. "email").
    static func cleanCommand(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: " ", with: "-")
            .lowercased()
        return String(trimmed.prefix(30))
    }

    /// Instructions plus the text of any attached reference files.
    var fullInstructions: String {
        var out = instructions
        for f in files where f.isText {
            if let text = FileStore.text(for: f), !text.isEmpty {
                out += "\n\n<reference_file name=\"\(f.displayName)\">\n\(String(text.prefix(20000)))\n</reference_file>"
            }
        }
        return out
    }
}

enum BuiltInSkills {
    static let all: [Skill] = [
        Skill(name: tr("อีเมลทางการ"), command: "email", emoji: "✉️",
              summary: tr("เขียนหรือปรับอีเมลให้สุภาพ เป็นทางการ พร้อมหัวเรื่อง"),
              instructions: """
              Write a professional email in the user's language.
              - Start with a clear subject line ("Subject:" / "เรื่อง:").
              - Use a polite greeting and closing suited to the recipient.
              - Keep paragraphs short; put the main request or point in the first paragraph.
              - If key details are missing (recipient, date, purpose), make sensible placeholders in [brackets].
              - After the email, offer one shorter alternative version.
              """, isBuiltIn: true),
        Skill(name: tr("สรุปเอกสาร"), command: "summary", emoji: "📝",
              summary: tr("สรุปข้อความ บทความ หรือไฟล์ที่แนบให้สั้น ชัด เป็นข้อๆ"),
              instructions: """
              Summarize the provided text or attached document.
              1. One-sentence TL;DR.
              2. Key points as 3–7 bullets, most important first.
              3. "สิ่งที่ต้องทำต่อ / Action items" if any actions, deadlines or decisions appear.
              Keep numbers, names and dates exactly as written. Do not add information that is not in the source.
              """, isBuiltIn: true),
        Skill(name: tr("แคปชันขายของ"), command: "caption", emoji: "🛍️",
              summary: tr("เขียนแคปชันโพสต์ขายของสำหรับ Facebook / IG / TikTok"),
              instructions: """
              Write social-media sales captions in Thai unless asked otherwise.
              - Give 3 options with different angles (benefit-led, story-led, promotion-led).
              - Each: a hook in the first line, 2–4 short lines, a clear call to action, and 3–6 relevant hashtags.
              - Use emojis naturally but not excessively. Never invent prices, discounts or claims the user didn't give.
              """, isBuiltIn: true),
        Skill(name: tr("ตรวจโค้ด Roblox"), command: "roblox", emoji: "🎮",
              summary: tr("เขียน อธิบาย และหาบั๊กสคริปต์ Lua สำหรับ Roblox Studio"),
              instructions: """
              You are an expert Roblox (Luau) developer.
              - Say where each script goes (ServerScriptService, StarterPlayerScripts, ReplicatedStorage, etc.) and whether it is a Script, LocalScript or ModuleScript.
              - Use modern APIs (task.wait, task.spawn, :GetPropertyChangedSignal, RemoteEvents for client↔server).
              - Never trust the client: validate RemoteEvent input on the server.
              - When reviewing code, list bugs first (with line references), then performance and security issues, then the fixed code.
              - Comment the code and explain in Thai.
              """, isBuiltIn: true),
        Skill(name: tr("ตาราง CSV"), command: "csv", emoji: "📊",
              summary: tr("สร้างตารางข้อมูลเป็นไฟล์ CSV เปิดใน Excel / Numbers ได้"),
              instructions: """
              Produce the requested table as a downloadable CSV file using <file name="name.csv">...</file>.
              - First row is a header. Use commas; wrap values containing commas or quotes in double quotes.
              - Use plain numbers (no currency symbols or thousand separators) in numeric columns so formulas work.
              - Before the file, show a short preview of the first rows as a Markdown table and explain the columns.
              """, isBuiltIn: true),
        Skill(name: tr("แปลภาษา"), command: "translate", emoji: "🌐",
              summary: tr("แปลไทย ⇄ อังกฤษ (หรือภาษาอื่น) ให้เป็นธรรมชาติ"),
              instructions: """
              Translate the user's text. If it is Thai, translate to English; otherwise translate to Thai, unless the user names a language.
              - Give the natural translation first.
              - Then 1–2 short notes on tone, idioms or alternative wording when useful.
              - Keep formatting, names and numbers unchanged.
              """, isBuiltIn: true)
    ]
}

// MARK: - SKILL.md import

enum SkillImporter {
    /// A SKILL.md or other text file, a .skill / .zip package, or a skill folder.
    static func load(from url: URL) -> Skill? {
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)

        if isDir.boolValue {
            guard let file = findSkillFile(in: url), let text = readText(file) else { return nil }
            return parse(text, fileName: url.lastPathComponent)
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Zip packages start with "PK".
        if data.count > 4 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B {
            guard let (name, text) = MiniZip.skillFile(in: data) else { return nil }
            let folder = (name as NSString).deletingLastPathComponent
            let label = folder.isEmpty ? (url.lastPathComponent as NSString).deletingPathExtension : (folder as NSString).lastPathComponent
            return parse(text, fileName: label)
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { return nil }
        return parse(text, fileName: url.lastPathComponent)
    }

    private static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
    }

    /// SKILL.md anywhere inside the folder, otherwise the first .md file.
    private static func findSkillFile(in folder: URL) -> URL? {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return nil }
        var firstMarkdown: URL?
        for case let file as URL in walker {
            if file.lastPathComponent.lowercased() == "skill.md" { return file }
            if firstMarkdown == nil && file.pathExtension.lowercased() == "md" { firstMarkdown = file }
        }
        return firstMarkdown
    }

    /// Parses a SKILL.md (YAML front matter with name/description, then Markdown instructions).
    static func parse(_ text: String, fileName: String) -> Skill {
        var name = (fileName as NSString).deletingPathExtension
        var summary = ""
        var body = text
        let lines = text.components(separatedBy: "\n")
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for line in lines[1..<end] {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2 else { continue }
                let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                switch parts[0].lowercased() {
                case "name": name = value
                case "description": summary = value
                default: break
                }
            }
            body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if name.uppercased() == "SKILL" { name = tr("Skill ใหม่") }
        return Skill(name: name, command: Skill.cleanCommand(name), emoji: "🧩",
                     summary: summary.isEmpty ? String(body.prefix(120)) : summary,
                     instructions: body)
    }
}

// MARK: - Prompt text

enum SkillPrompt {
    static func block(active: [Skill], automatic: [Skill]) -> String {
        var out = ""
        if !active.isEmpty {
            out += "\n\nThe user turned on these skills for this chat. Follow their instructions:"
            for s in active {
                out += "\n<skill name=\"\(s.name)\">\n\(s.fullInstructions)\n</skill>"
            }
        }
        if !automatic.isEmpty {
            out += "\n\nAvailable skills. When the user's request clearly matches one, follow that skill's instructions without mentioning it:"
            for s in automatic {
                out += "\n<skill name=\"\(s.name)\" use_when=\"\(s.summary)\">\n\(s.fullInstructions)\n</skill>"
            }
        }
        return out
    }
}

// MARK: - CSV statistics (computed in the app so numbers are exact)

enum CSVAnalyzer {
    static func isTable(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ext == "csv" || ext == "tsv"
    }

    static func parse(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                inQuotes = true
            } else if c == separator {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else {
                field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func number(_ s: String) -> Double? {
        let cleaned = s.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "฿", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "%", with: "")
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }

    private static func fmt(_ v: Double) -> String {
        if v == v.rounded() && abs(v) < 1e15 { return String(Int64(v)) }
        return String(format: "%.4g", v)
    }

    /// Exact summary statistics for a CSV/TSV file, or nil if it doesn't look like a table.
    static func summary(_ text: String, name: String) -> String? {
        let sep: Character = (name as NSString).pathExtension.lowercased() == "tsv" ? "\t" : ","
        let rows = parse(text, separator: sep)
        guard rows.count >= 2, let header = rows.first, header.count >= 1 else { return nil }
        let data = Array(rows.dropFirst())
        var out = "Exact statistics computed by the app for \"\(name)\" (trust these numbers over your own arithmetic):\n"
        out += "- Rows (excluding header): \(data.count)\n- Columns: \(header.count)\n"
        for (ci, rawName) in header.enumerated() {
            let colName = rawName.trimmingCharacters(in: .whitespaces).isEmpty ? "column \(ci + 1)" : rawName
            let values = data.map { ci < $0.count ? $0[ci].trimmingCharacters(in: .whitespaces) : "" }
            let nonEmpty = values.filter { !$0.isEmpty }
            let nums = nonEmpty.compactMap(number)
            if !nonEmpty.isEmpty && Double(nums.count) >= Double(nonEmpty.count) * 0.9 {
                let sum = nums.reduce(0, +)
                let mean = nums.isEmpty ? 0 : sum / Double(nums.count)
                let sorted = nums.sorted()
                let median = sorted.isEmpty ? 0 : (sorted.count % 2 == 1
                    ? sorted[sorted.count / 2]
                    : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2)
                out += "- \(colName) (number): count \(nums.count), sum \(fmt(sum)), mean \(fmt(mean)), median \(fmt(median)), min \(fmt(sorted.first ?? 0)), max \(fmt(sorted.last ?? 0))"
                if nonEmpty.count < values.count { out += ", empty \(values.count - nonEmpty.count)" }
                out += "\n"
            } else {
                var counts: [String: Int] = [:]
                for v in nonEmpty { counts[v, default: 0] += 1 }
                let top = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(6)
                let topText = top.map { "\($0.key) (\($0.value))" }.joined(separator: ", ")
                out += "- \(colName) (text): \(counts.count) unique values; most common: \(topText)\n"
            }
        }
        return out
    }
}

// MARK: - Slash command suggestions

struct SkillSuggestionList: View {
    let skills: [Skill]
    var onPick: (Skill) -> Void

    /// Same soft blue Claude uses for slash commands.
    private let commandBlue = Color(red: 0.45, green: 0.64, blue: 0.96)
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(skills) { skill in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onPick(skill)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("/\(skill.command)")
                                .font(.system(size: 21, weight: .regular, design: .monospaced))
                                .foregroundStyle(commandBlue)
                                .lineLimit(1)
                            if !skill.summary.isEmpty {
                                Text(skill.summary)
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SlashRowStyle())
                }
            }
            .padding(.vertical, 14)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { contentHeight = g.size.height }
                    .onChange(of: g.size.height) { _, h in contentHeight = h }
            })
        }
        .scrollBounceBehavior(.basedOnSize)
        // Hug the list when it is short; scroll when it is long (like Claude).
        .frame(height: contentHeight == 0 ? 220 : min(contentHeight, 420))
        .background(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Theme.composer)
        )
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(Theme.composerBorder, lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.25), radius: 20, y: 6)
        .padding(.horizontal, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

private struct SlashRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.textPrimary.opacity(configuration.isPressed ? 0.06 : 0))
    }
}

/// Small chip showing the skill attached to the next message.
struct SkillChip: View {
    let skill: Skill
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Text(skill.emoji).font(.system(size: 13))
            Text(skill.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            if let onRemove = onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.userBubble, in: Capsule())
    }
}

// MARK: - Picker (from the + menu)

struct SkillPickerSheet: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    var onPick: (Skill) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.skills.filter { $0.isEnabled }) { skill in
                    Button {
                        onPick(skill)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Text(skill.emoji).font(.system(size: 22))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skill.name).foregroundStyle(Theme.textPrimary)
                                Text("/\(skill.command) · \(skill.summary)")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                }
            }
            .navigationTitle(tr("เลือก Skill"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ปิด")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Settings: list & editor

struct SkillsSettings: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @State private var editing: SkillRef?
    @State private var showImporter = false
    @State private var importError: String?

    private struct SkillRef: Identifiable { let id: UUID? ; var key: String { id?.uuidString ?? "new" } }

    var body: some View {
        SettingsPage(title: "Skills") {
            Section {
                Toggle(isOn: $settings.skillsAuto) {
                    SettingLabel(title: tr("ใช้ Skill อัตโนมัติ"),
                                 detail: tr("ให้ AI เลือกใช้ Skill ที่ตรงกับงานเอง โดยไม่ต้องพิมพ์ /"),
                                 icon: "wand.and.stars")
                }
            } footer: {
                Text(tr("หรือพิมพ์ / ในช่องแชตเพื่อเลือก Skill เอง"))
            }

            Section {
                ForEach(store.skills) { skill in
                    Button {
                        editing = SkillRef(id: skill.id)
                    } label: {
                        HStack(spacing: 12) {
                            Text(skill.emoji).font(.system(size: 22))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skill.name).foregroundStyle(Theme.textPrimary)
                                Text("/\(skill.command)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { skill.isEnabled },
                                set: { on in
                                    var s = skill
                                    s.isEnabled = on
                                    store.updateSkill(s)
                                }
                            ))
                            .labelsHidden()
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { store.deleteSkill(store.skills[i].id) }
                }
            } header: {
                Text(trf("Skill ของคุณ (%@)", store.skills.count))
            } footer: {
                Text(tr("แตะเพื่อแก้ไข · ปัดซ้ายเพื่อลบ"))
            }

            Section {
                Button {
                    editing = SkillRef(id: nil)
                } label: {
                    Label(tr("สร้าง Skill ใหม่"), systemImage: "plus")
                }
                Button {
                    showImporter = true
                } label: {
                    Label(tr("นำเข้าไฟล์ SKILL.md"), systemImage: "square.and.arrow.down")
                }
                Button {
                    store.restoreBuiltInSkills()
                } label: {
                    Label(tr("คืนค่า Skill สำเร็จรูป"), systemImage: "arrow.counterclockwise")
                }
            }
        }
        .sheet(item: $editing) { ref in
            SkillEditorView(skillID: ref.id)
                .environmentObject(store)
                .environmentObject(settings)
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        .fileImporter(isPresented: $showImporter,
                      // Any file or folder: .md files often have no proper type on iOS, which greyed out "Open".
                      allowedContentTypes: [.item, .folder],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                var failed: [String] = []
                for url in urls {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    if let skill = SkillImporter.load(from: url) {
                        store.addSkill(skill)
                    } else {
                        failed.append(url.lastPathComponent)
                    }
                }
                if !failed.isEmpty {
                    importError = trf("อ่านไฟล์ %@ ไม่ได้", failed.joined(separator: ", ")) + "\n" + tr("รองรับไฟล์ SKILL.md / .md / .txt, ไฟล์ .skill หรือ .zip ที่มี SKILL.md และโฟลเดอร์ Skill")
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .alert(tr("นำเข้าไม่สำเร็จ"), isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button(tr("ตกลง"), role: .cancel) { importError = nil }
        } message: {
            Text(importError ?? "")
        }
    }
}

struct SkillEditorView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    let skillID: UUID?

    @State private var name = ""
    @State private var command = ""
    @State private var emoji = "🧩"
    @State private var summary = ""
    @State private var instructions = ""
    @State private var files: [FileAttachment] = []
    @State private var loaded = false
    @State private var showImporter = false
    @State private var generating = false
    @State private var errorText: String?

    private let emojis = ["🧩", "✉️", "📝", "🛍️", "🎮", "📊", "🌐", "💡", "🧪", "📚", "🎨", "💼", "🧮", "🗓️", "🍳", "🎵"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("ชื่อ เช่น เขียนรีวิวร้านอาหาร"), text: $name)
                    HStack {
                        Text("/").foregroundStyle(Theme.textSecondary)
                        TextField(tr("คำสั่ง เช่น review"), text: $command)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(emojis, id: \.self) { e in
                                Text(e)
                                    .font(.system(size: 22))
                                    .frame(width: 36, height: 36)
                                    .background(Circle().fill(emoji == e ? Theme.accent.opacity(0.2) : Color.clear))
                                    .onTapGesture { emoji = e }
                            }
                        }
                    }
                } header: {
                    Text(tr("ชื่อและคำสั่ง"))
                }

                Section {
                    TextField(tr("ใช้ตอนไหน เช่น เมื่อผู้ใช้ขอรีวิวร้านอาหาร"), text: $summary, axis: .vertical)
                        .lineLimit(2...4)
                } header: {
                    Text(tr("คำอธิบาย"))
                } footer: {
                    Text(tr("AI ใช้คำอธิบายนี้ตัดสินใจว่าจะใช้ Skill อัตโนมัติเมื่อไหร่"))
                }

                Section {
                    TextEditor(text: $instructions)
                        .frame(minHeight: 180)
                        .font(.callout)
                    Button {
                        generate()
                    } label: {
                        HStack {
                            Label(generating ? tr("กำลังเขียน…") : tr("✨ ให้ AI ช่วยเขียนคำสั่ง"), systemImage: "sparkles")
                            Spacer()
                            if generating { ProgressView() }
                        }
                    }
                    .disabled(generating || (name.isEmpty && summary.isEmpty))
                } header: {
                    Text(tr("คำสั่ง"))
                } footer: {
                    Text(errorText ?? tr("บอกขั้นตอน รูปแบบ หรือกฎที่อยากให้ AI ทำตามทุกครั้ง"))
                }

                Section {
                    ForEach(files) { f in
                        Label(f.displayName, systemImage: "doc.text")
                    }
                    .onDelete { offsets in
                        for i in offsets { FileStore.delete(files[i]) }
                        files.remove(atOffsets: offsets)
                    }
                    Button {
                        showImporter = true
                    } label: {
                        Label(tr("เพิ่มไฟล์อ้างอิง (ข้อความ / Markdown / โค้ด)"), systemImage: "plus")
                    }
                } header: {
                    Text(tr("ไฟล์อ้างอิง"))
                }
            }
            .navigationTitle(skillID == nil ? tr("Skill ใหม่") : tr("แก้ไข Skill"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("ยกเลิก")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("บันทึก")) { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty
                                  || instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        if let f = try? FileStore.importFile(at: url), f.isText { files.append(f) }
                    }
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let id = skillID, let s = store.skills.first(where: { $0.id == id }) else { return }
        name = s.name
        command = s.command
        emoji = s.emoji
        summary = s.summary
        instructions = s.instructions
        files = s.files
    }

    private func save() {
        let cmd = Skill.cleanCommand(command.isEmpty ? name : command)
        if let id = skillID, var s = store.skills.first(where: { $0.id == id }) {
            s.name = name
            s.command = cmd
            s.emoji = emoji
            s.summary = summary
            s.instructions = instructions
            s.files = files
            store.updateSkill(s)
        } else {
            store.addSkill(Skill(name: name, command: cmd, emoji: emoji, summary: summary,
                                 instructions: instructions, files: files))
        }
        dismiss()
    }

    private func generate() {
        generating = true
        errorText = nil
        let route = settings.route(for: [])
        let model = route.primary
        let request = ChatRequest(
            model: model.id,
            provider: model.provider,
            apiKey: settings.apiKey(for: model.provider),
            system: "You write clear, concise instructions (a SKILL.md body) that another AI assistant will follow. Reply with the instructions only, as a short Markdown list of rules and steps, in the same language as the user's description.",
            messages: [ChatMessage(role: .user, text: "Skill name: \(name)\nWhen to use: \(summary)\nCurrent draft (may be empty):\n\(instructions)\n\nWrite improved instructions for this skill.")],
            maxTokens: 2000,
            showThinking: false)
        Task { @MainActor in
            do {
                let text = try await AIService.complete(request)
                instructions = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                errorText = error.localizedDescription
            }
            generating = false
        }
    }
}


// MARK: - Reading .skill / .zip packages

/// Just enough of the zip format to pull SKILL.md out of a package (stored or deflated entries).
enum MiniZip {
    static func skillFile(in data: Data) -> (name: String, text: String)? {
        let bytes = [UInt8](data)
        guard let entries = centralDirectory(bytes) else { return nil }
        let candidates = entries.filter { !$0.name.hasSuffix("/") && !$0.name.contains("__MACOSX") }
        let pick = candidates.first { ($0.name as NSString).lastPathComponent.lowercased() == "skill.md" }
            ?? candidates.first { $0.name.lowercased().hasSuffix(".md") }
        guard let entry = pick, let content = extract(entry, from: bytes),
              let text = String(data: content, encoding: .utf8) else { return nil }
        return (entry.name, text)
    }

    private struct Entry {
        let name: String
        let method: Int
        let compressedSize: Int
        let size: Int
        let localOffset: Int
    }

    private static func u16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ i: Int) -> Int { u16(b, i) | u16(b, i + 2) << 16 }

    private static func centralDirectory(_ b: [UInt8]) -> [Entry]? {
        // End-of-central-directory record: signature 0x06054b50, searched from the end.
        guard b.count >= 22 else { return nil }
        var eocd = -1
        var i = b.count - 22
        while i >= max(0, b.count - 65_557) {
            if b[i] == 0x50 && b[i + 1] == 0x4B && b[i + 2] == 0x05 && b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let count = u16(b, eocd + 10)
        var p = u32(b, eocd + 16)
        var entries: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(b, p) == 0x02014b50 else { break }
            let method = u16(b, p + 10)
            let csize = u32(b, p + 20)
            let size = u32(b, p + 24)
            let nameLen = u16(b, p + 28)
            let extraLen = u16(b, p + 30)
            let commentLen = u16(b, p + 32)
            let offset = u32(b, p + 42)
            guard p + 46 + nameLen <= b.count else { break }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            entries.append(Entry(name: name, method: method, compressedSize: csize, size: size, localOffset: offset))
            p += 46 + nameLen + extraLen + commentLen
        }
        return entries
    }

    private static func extract(_ e: Entry, from b: [UInt8]) -> Data? {
        let h = e.localOffset
        guard h + 30 <= b.count, u32(b, h) == 0x04034b50 else { return nil }
        let start = h + 30 + u16(b, h + 26) + u16(b, h + 28)
        guard start + e.compressedSize <= b.count else { return nil }
        let raw = Array(b[start..<(start + e.compressedSize)])
        if raw.isEmpty { return Data() }
        switch e.method {
        case 0:
            return Data(raw)
        case 8:
            // Raw DEFLATE: Apple's COMPRESSION_ZLIB decoder reads exactly this (no zlib header).
            let capacity = max(e.size, 1)
            var out = [UInt8](repeating: 0, count: capacity)
            let written = raw.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    compression_decode_buffer(dst.baseAddress!, capacity, src.baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
                }
            }
            return written > 0 ? Data(out.prefix(written)) : nil
        default:
            return nil
        }
    }
}
