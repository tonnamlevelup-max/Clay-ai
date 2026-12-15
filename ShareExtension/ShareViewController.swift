import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// What the extension hands to the app. The app reads the same JSON (see SharedInbox.swift).
struct SharePayload: Codable {
    struct Blob: Codable { var name: String; var data: Data }
    var text: String = ""
    var images: [Data] = []
    var files: [Blob] = []
    var date = Date()
}

enum ShareBridge {
    /// Named pasteboards are shared between apps signed by the same team, so no App Group is needed.
    static let pasteboardName = UIPasteboard.Name("app.mali.chat.share")
    static let type = "app.mali.chat.share-payload"
}

private var isThai: Bool { (Locale.preferredLanguages.first ?? "").hasPrefix("th") }
private func L(_ th: String, _ en: String) -> String { isThai ? th : en }

@MainActor
final class ShareModel: ObservableObject {
    @Published var text = ""
    @Published var images: [UIImage] = []
    @Published var files: [SharePayload.Blob] = []
    @Published var note = ""
    @Published var loading = true
    @Published var problem: String?

    func load(_ context: NSExtensionContext?) async {
        defer { loading = false }
        let items = (context?.inputItems as? [NSExtensionItem]) ?? []
        var texts: [String] = []
        var titles: [String] = []
        for item in items {
            if let t = item.attributedContentText?.string.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                titles.append(t)
            }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier), images.count < 6 {
                    if let data = await Self.data(provider, UTType.image.identifier), let img = UIImage(data: data) {
                        images.append(Self.shrink(img))
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                    if let data = await Self.data(provider, UTType.pdf.identifier) {
                        files.append(.init(name: provider.suggestedName.map { $0.hasSuffix(".pdf") ? $0 : $0 + ".pdf" } ?? "file.pdf", data: data))
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                          let url = await Self.url(provider), !url.isFileURL {
                    texts.append(url.absoluteString)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
                          let s = await Self.string(provider) {
                    texts.append(s)
                } else if provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
                    // Text-based files: .txt .md .csv .json, code…
                    if let data = await Self.data(provider, UTType.text.identifier), data.count < 2_000_000 {
                        files.append(.init(name: provider.suggestedName ?? "file.txt", data: data))
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.data.identifier) {
                    problem = L("บางไฟล์ Clay ยังเปิดไม่ได้ (รองรับรูป PDF และไฟล์ข้อความ)",
                                "Some files can't be opened by Clay yet (images, PDF and text files work)")
                }
            }
        }
        // Safari gives the page title as text and the link as a URL.
        for t in titles where !texts.contains(where: { $0.contains(t) || t.contains($0) }) { texts.insert(t, at: 0) }
        text = texts.joined(separator: "\n")
    }

    func payload() -> SharePayload {
        var p = SharePayload()
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        p.text = [note, text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        p.images = images.compactMap { $0.jpegData(compressionQuality: 0.85) }
        p.files = files
        return p
    }

    var isEmpty: Bool { text.isEmpty && images.isEmpty && files.isEmpty }

    // MARK: Loading helpers

    nonisolated static func data(_ p: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { c in
            p.loadDataRepresentation(forTypeIdentifier: type) { data, _ in c.resume(returning: data) }
        }
    }

    nonisolated static func url(_ p: NSItemProvider) async -> URL? {
        await withCheckedContinuation { c in
            p.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                c.resume(returning: (item as? URL) ?? (item as? NSURL).map { $0 as URL } ?? (item as? String).flatMap(URL.init(string:)))
            }
        }
    }

    nonisolated static func string(_ p: NSItemProvider) async -> String? {
        await withCheckedContinuation { c in
            p.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let s = item as? String { c.resume(returning: s) }
                else if let d = item as? Data { c.resume(returning: String(data: d, encoding: .utf8)) }
                else { c.resume(returning: nil) }
            }
        }
    }

    static func shrink(_ img: UIImage) -> UIImage {
        let maxSide: CGFloat = 2048
        let size = img.size
        guard max(size.width, size.height) > maxSide else { return img }
        let scale = maxSide / max(size.width, size.height)
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}

// MARK: - Controller

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let card = ShareCard(model: model, onCancel: { [weak self] in self?.cancel() }, onSend: { [weak self] in self?.send() })
        let host = UIHostingController(rootView: card)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        let context = extensionContext
        Task { await model.load(context) }
    }

    private func cancel() {
        extensionContext?.cancelRequest(withError: NSError(domain: "Clay", code: 0))
    }

    private func send() {
        let payload = model.payload()
        if let data = try? JSONEncoder().encode(payload), let pb = UIPasteboard(name: ShareBridge.pasteboardName, create: true) {
            pb.setData(data, forPasteboardType: ShareBridge.type)
        }
        openApp(URL(string: "clay://share")!)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }

    /// Extensions can't call UIApplication.open directly (it's marked unavailable for extensions),
    /// so find the application in the responder chain and call openURL:options:completionHandler: by selector.
    private func openApp(_ url: URL) {
        typealias OpenFn = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?) -> Void
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let r = responder {
            if let app = r as? UIApplication, app.responds(to: selector) {
                let fn = unsafeBitCast(app.method(for: selector), to: OpenFn.self)
                fn(app, selector, url as NSURL, NSDictionary(), nil)
                return
            }
            responder = r.next
        }
    }
}

// MARK: - UI

struct ShareCard: View {
    @ObservedObject var model: ShareModel
    var onCancel: () -> Void
    var onSend: () -> Void
    @FocusState private var focused: Bool

    private let clay = Color(red: 0.79, green: 0.39, blue: 0.26)

    var body: some View {
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button(L("ยกเลิก", "Cancel"), action: onCancel)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Clay").font(.headline)
                    Spacer()
                    Button(action: onSend) {
                        Text(L("ส่ง", "Send"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 7)
                            .background(Capsule().fill(model.isEmpty && model.note.isEmpty ? Color.gray : clay))
                    }
                    .disabled(model.loading || (model.isEmpty && model.note.trimmingCharacters(in: .whitespaces).isEmpty))
                }

                if model.loading {
                    HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 20)
                } else {
                    if !model.images.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(model.images.enumerated()), id: \.offset) { _, img in
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 76, height: 76)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }
                    }
                    ForEach(Array(model.files.enumerated()), id: \.offset) { _, f in
                        Label(f.name, systemImage: f.name.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "doc.text")
                            .font(.footnote)
                            .lineLimit(1)
                    }
                    if !model.text.isEmpty {
                        Text(model.text)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
                    }
                    if let p = model.problem {
                        Text(p).font(.caption).foregroundStyle(.orange)
                    }
                    TextField(L("พิมพ์ถึง Clay เช่น สรุปให้หน่อย (ไม่ใส่ก็ได้)", "Message to Clay, e.g. summarize this (optional)"),
                              text: $model.note, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focused)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground)))
                }
                Text(L("Clay จะเปิดแชตใหม่พร้อมสิ่งที่แชร์", "Clay opens a new chat with what you shared"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color(.systemBackground)))
            .shadow(color: .black.opacity(0.25), radius: 24, y: 8)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { focused = true } }
    }
}
