import SwiftUI
import UniformTypeIdentifiers

// MARK: - Create / edit a project

struct ProjectEditorView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    /// nil = create a new project.
    let projectID: UUID?
    var onCreated: (Project) -> Void = { _ in }

    @State private var name = ""
    @State private var emoji = "📁"
    @State private var instructions = ""
    @State private var files: [FileAttachment] = []
    @State private var showImporter = false
    @State private var importError: String?
    @State private var confirmDelete = false
    @State private var loaded = false

    static let emojis = ["📁", "💼", "🎮", "💻", "📚", "💡", "✍️", "🎨", "🧪", "📈", "🏠", "🚀", "❤️", "🍳", "✈️", "🎵"]

    private var isNew: Bool { projectID == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ชื่อโปรเจกต์ เช่น เกม Roblox", text: $name)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 10) {
                        ForEach(Self.emojis, id: \.self) { e in
                            Text(e)
                                .font(.system(size: 24))
                                .frame(width: 36, height: 36)
                                .background(
                                    Circle().fill(emoji == e ? Theme.accent.opacity(0.2) : Color.clear)
                                )
                                .onTapGesture { emoji = e }
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("ชื่อและไอคอน")
                }

                Section {
                    TextEditor(text: $instructions)
                        .frame(minHeight: 120)
                        .font(.callout)
                } header: {
                    Text("คำสั่งสำหรับโปรเจกต์")
                } footer: {
                    Text("AI จะทำตามนี้ทุกแชตในโปรเจกต์ เช่น \"ช่วยเขียนสคริปต์ Lua สำหรับ Roblox Studio อธิบายเป็นภาษาไทย ใส่คอมเมนต์ในโค้ดเสมอ\"")
                }

                Section {
                    ForEach(files) { file in
                        HStack(spacing: 10) {
                            Image(systemName: file.isPDF ? "doc.richtext" : "doc.plaintext")
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(file.displayName).lineLimit(1)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { FileStore.delete(files[i]) }
                        files.remove(atOffsets: offsets)
                    }
                    Button {
                        showImporter = true
                    } label: {
                        Label("เพิ่มไฟล์ (PDF, ข้อความ, โค้ด)", systemImage: "plus")
                    }
                } header: {
                    Text("ไฟล์อ้างอิง (\(files.count))")
                } footer: {
                    Text("AI จะอ่านไฟล์เหล่านี้ทุกครั้งที่คุยในโปรเจกต์ ไฟล์ยิ่งเยอะยิ่งใช้โควตามากขึ้น ปัดซ้ายเพื่อลบ")
                }

                if !isNew {
                    Section {
                        Button("ลบโปรเจกต์", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("แชตในโปรเจกต์จะไม่ถูกลบ แต่จะกลายเป็นแชตทั่วไป")
                    }
                }
            }
            .navigationTitle(isNew ? "โปรเจกต์ใหม่" : "แก้ไขโปรเจกต์")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("ยกเลิก") {
                        if isNew { for f in files { FileStore.delete(f) } }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "สร้าง" : "บันทึก") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.pdf, .plainText, .text, .sourceCode, .json, .commaSeparatedText, .xml, .html],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    var problems: [String] = []
                    for url in urls.prefix(10) {
                        do {
                            files.append(try FileStore.importFile(at: url))
                        } catch {
                            problems.append(error.localizedDescription)
                        }
                    }
                    if !problems.isEmpty { importError = problems.joined(separator: "\n") }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .alert("เพิ่มไฟล์ไม่สำเร็จ", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("ตกลง", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .confirmationDialog("ลบโปรเจกต์นี้?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("ลบโปรเจกต์", role: .destructive) {
                    if let id = projectID { store.deleteProject(id) }
                    dismiss()
                }
                Button("ยกเลิก", role: .cancel) {}
            }
            .onAppear(perform: loadProject)
        }
    }

    private func loadProject() {
        guard !loaded else { return }
        loaded = true
        guard let p = store.project(projectID) else { return }
        name = p.name
        emoji = p.emoji
        instructions = p.instructions
        files = p.files
    }

    private func save() {
        if let id = projectID, var p = store.project(id) {
            // Delete files the user removed from an existing project.
            let keep = Set(files.map { $0.id })
            for f in p.files where !keep.contains(f.id) { FileStore.delete(f) }
            p.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            p.emoji = emoji
            p.instructions = instructions
            p.files = files
            store.updateProject(p)
            dismiss()
        } else {
            let p = store.createProject(name: name, emoji: emoji, instructions: instructions)
            if !files.isEmpty { store.addFiles(files, toProject: p.id) }
            dismiss()
            onCreated(p)
        }
    }
}

// MARK: - Project page

struct ProjectDetailView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    let projectID: UUID
    var onNewChat: () -> Void
    var onOpenChat: (UUID) -> Void

    @State private var showEditor = false

    var body: some View {
        NavigationStack {
            Group {
                if let project = store.project(projectID) {
                    List {
                        Section {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 12) {
                                    Text(project.emoji).font(.system(size: 40))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name)
                                            .font(.system(size: 22, weight: .semibold, design: .serif))
                                            .foregroundStyle(Theme.textPrimary)
                                        Text("\(store.conversations(in: projectID).count) แชต · \(project.files.count) ไฟล์")
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                                if !project.instructions.isEmpty {
                                    Text(project.instructions)
                                        .font(.footnote)
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(4)
                                }
                                Button {
                                    dismiss()
                                    onNewChat()
                                } label: {
                                    Label("แชตใหม่ในโปรเจกต์นี้", systemImage: "plus.bubble")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(Theme.accent)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .padding(.top, 4)
                            }
                            .padding(.vertical, 6)
                        }

                        if !project.files.isEmpty {
                            Section("ไฟล์อ้างอิง") {
                                ForEach(project.files) { file in
                                    Label(file.displayName, systemImage: file.isPDF ? "doc.richtext" : "doc.plaintext")
                                        .lineLimit(1)
                                }
                            }
                        }

                        Section("แชตในโปรเจกต์") {
                            let chats = store.conversations(in: projectID)
                            if chats.isEmpty {
                                Text("ยังไม่มีแชต")
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            ForEach(chats) { c in
                                Button {
                                    dismiss()
                                    onOpenChat(c.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.title)
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Text(c.updatedAt, style: .relative)
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                }
                            }
                        }
                    }
                } else {
                    Text("ไม่พบโปรเจกต์")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .navigationTitle("โปรเจกต์")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("ปิด") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("แก้ไข") { showEditor = true }
                }
            }
            .sheet(isPresented: $showEditor) {
                ProjectEditorView(projectID: projectID)
                    .environmentObject(store)
                    .environmentObject(settings)
                    .preferredColorScheme(settings.appearance.colorScheme)
            }
        }
    }
}

// MARK: - Memory list

struct MemoryListView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var settings: AppSettings
    @State private var newText = ""
    @State private var confirmClear = false
    @State private var editing: MemoryItem?
    @State private var editText = ""

    var body: some View {
        List {
            Section {
                Toggle("ให้ AI จำเรื่องสำคัญอัตโนมัติ", isOn: $settings.memoryEnabled)
            } footer: {
                Text("AI จะเก็บข้อมูลที่ควรจำจากแชต เช่น ชื่อ งาน หรือสิ่งที่ชอบ แล้วนำไปใช้ในทุกแชต ข้อมูลเก็บในเครื่องนี้เท่านั้น")
            }

            Section {
                HStack {
                    TextField("เพิ่มเอง เช่น ฉันชอบคำตอบสั้นๆ", text: $newText)
                    Button {
                        store.addMemory(newText)
                        newText = ""
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(newText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            Section {
                if store.memories.isEmpty {
                    Text("ยังไม่มีความจำ")
                        .foregroundStyle(Theme.textSecondary)
                }
                ForEach(store.memories.reversed()) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.text)
                            .foregroundStyle(Theme.textPrimary)
                        Text(item.createdAt, style: .date)
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.deleteMemory(item.id)
                        } label: {
                            Label("ลบ", systemImage: "trash")
                        }
                        Button {
                            editText = item.text
                            editing = item
                        } label: {
                            Label("แก้ไข", systemImage: "pencil")
                        }
                        .tint(.orange)
                    }
                }
            } header: {
                Text("สิ่งที่ AI จำได้ (\(store.memories.count))")
            } footer: {
                if !store.memories.isEmpty {
                    Text("ปัดซ้ายเพื่อแก้ไขหรือลบ")
                }
            }

            if !store.memories.isEmpty {
                Section {
                    Button("ลบความจำทั้งหมด", role: .destructive) { confirmClear = true }
                }
            }
        }
        .navigationTitle("ความจำ")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("ลบความจำทั้งหมด?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("ลบทั้งหมด", role: .destructive) { store.clearMemories() }
            Button("ยกเลิก", role: .cancel) {}
        }
        .alert("แก้ไขความจำ", isPresented: Binding(
            get: { editing != nil },
            set: { if !$0 { editing = nil } }
        )) {
            TextField("ความจำ", text: $editText)
            Button("บันทึก") {
                if var item = editing {
                    item.text = editText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if item.text.isEmpty { store.deleteMemory(item.id) } else { store.updateMemory(item) }
                }
                editing = nil
            }
            Button("ยกเลิก", role: .cancel) { editing = nil }
        }
    }
}
