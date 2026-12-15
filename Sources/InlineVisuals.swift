import SwiftUI
import UIKit
import Charts
import WebKit

// MARK: - Inline visual container

struct InlineVisualView: View {
    let visual: InlineVisual

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !visual.title.isEmpty {
                Text(visual.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
            }
            if !visual.isComplete {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(tr("กำลังวาด…"))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else if visual.type == "chart" {
                ChartVisual(spec: visual.content)
            } else {
                AutoHeightWebView(html: ArtifactRenderer.html(for: Artifact(
                    id: "inline",
                    type: visual.type == "mermaid" ? "mermaid" : (visual.type == "svg" ? "svg" : "html"),
                    title: visual.title,
                    language: "",
                    content: visual.content,
                    isComplete: true)))
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
        .transition(.opacity)
    }
}

// MARK: - Native charts (Swift Charts, works offline)

struct ChartVisual: View {
    let spec: String

    private struct Point: Identifiable {
        let id: Int
        let label: String
        let series: String
        let value: Double
    }

    private struct Parsed {
        var type: String = "bar"
        var points: [Point] = []
        var seriesCount: Int = 0
    }

    private var parsed: Parsed {
        var result = Parsed()
        guard let data = spec.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return result }
        result.type = (json["type"] as? String ?? "bar").lowercased()
        let labels = (json["labels"] as? [Any])?.map { "\($0)" } ?? []
        let datasets = json["datasets"] as? [[String: Any]] ?? []
        result.seriesCount = datasets.count
        var n = 0
        for (di, ds) in datasets.enumerated() {
            let name = ds["label"] as? String ?? trf("ชุดที่ %@", di + 1)
            let values = (ds["data"] as? [Any]) ?? []
            for (i, raw) in values.enumerated() {
                let v: Double
                if let num = raw as? NSNumber { v = num.doubleValue }
                else if let str = raw as? String, let d = Double(str) { v = d }
                else { continue }
                let label = i < labels.count ? labels[i] : "\(i + 1)"
                result.points.append(Point(id: n, label: label, series: name, value: v))
                n += 1
            }
        }
        return result
    }

    var body: some View {
        let p = parsed
        if p.points.isEmpty {
            Text(tr("อ่านข้อมูลกราฟไม่ได้"))
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 80)
        } else if p.type == "pie" || p.type == "doughnut" {
            Chart(p.points) { point in
                SectorMark(angle: .value(tr("ค่า"), point.value),
                           innerRadius: .ratio(0.55),
                           angularInset: 1.5)
                    .cornerRadius(4)
                    .foregroundStyle(by: .value(tr("หมวด"), point.label))
            }
            .frame(height: 230)
        } else if p.type == "line" {
            Chart(p.points) { point in
                LineMark(x: .value(tr("หมวด"), point.label), y: .value(tr("ค่า"), point.value))
                    .foregroundStyle(by: .value(tr("ชุด"), point.series))
                    .interpolationMethod(.catmullRom)
                PointMark(x: .value(tr("หมวด"), point.label), y: .value(tr("ค่า"), point.value))
                    .foregroundStyle(by: .value(tr("ชุด"), point.series))
                    .symbolSize(24)
            }
            .chartLegend(p.seriesCount > 1 ? .visible : .hidden)
            .frame(height: 220)
        } else if p.type == "area" {
            Chart(p.points) { point in
                AreaMark(x: .value(tr("หมวด"), point.label), y: .value(tr("ค่า"), point.value))
                    .foregroundStyle(by: .value(tr("ชุด"), point.series))
                    .interpolationMethod(.catmullRom)
            }
            .chartLegend(p.seriesCount > 1 ? .visible : .hidden)
            .frame(height: 220)
        } else {
            Chart(p.points) { point in
                BarMark(x: .value(tr("หมวด"), point.label), y: .value(tr("ค่า"), point.value))
                    .foregroundStyle(by: .value(tr("ชุด"), point.series))
                    .position(by: .value(tr("ชุด"), point.series))
                    .cornerRadius(4)
            }
            .chartLegend(p.seriesCount > 1 ? .visible : .hidden)
            .frame(height: 220)
        }
    }
}

// MARK: - Web view that sizes itself to its content

struct AutoHeightWebView: View {
    let html: String
    @State private var height: CGFloat = 220

    var body: some View {
        HeightReportingWebView(html: html, height: $height)
            .frame(height: height)
    }
}

struct HeightReportingWebView: UIViewRepresentable {
    let html: String
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero)
        view.navigationDelegate = context.coordinator
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .clear
        context.coordinator.lastHTML = html
        view.loadHTMLString(html, baseURL: nil)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            uiView.loadHTMLString(html, baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: HeightReportingWebView
        var lastHTML = ""

        init(_ parent: HeightReportingWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measure(webView)
            // Mermaid and other scripts draw after load; measure again shortly after.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.measure(webView) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in self?.measure(webView) }
        }

        private func measure(_ webView: WKWebView) {
            webView.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") { [weak self] result, _ in
                guard let self = self, let number = result as? NSNumber else { return }
                let h = min(max(CGFloat(number.doubleValue), 60), 900)
                DispatchQueue.main.async {
                    if abs(self.parent.height - h) > 1 { self.parent.height = h }
                }
            }
        }
    }
}

// MARK: - Generated file card

struct GeneratedFileCard: View {
    let file: GeneratedFile
    @State private var showPreview = false
    @State private var shareItem: SharedFile?
    @State private var officeURL: URL?
    @State private var quickLook: SharedFile?

    private var ext: String { (file.name as NSString).pathExtension.lowercased() }
    private var office: OfficeFormat? { OfficeFormat(fileName: file.name) }

    /// Word / Excel / PowerPoint: build the real file once, when first needed.
    private func officeFile() -> URL? {
        if let officeURL, FileManager.default.fileExists(atPath: officeURL.path) { return officeURL }
        let url = OfficeExporter.make(name: file.name, content: file.content)
        officeURL = url
        return url
    }

    private var subtitle: String {
        guard file.isComplete else { return tr("กำลังเขียนไฟล์…") }
        if let office { return office.label + " · ." + office.rawValue }
        return "\(ext.uppercased()) · \(ByteCountFormatter.string(fromByteCount: Int64(file.content.utf8.count), countStyle: .file))"
    }

    private var icon: String {
        if let office { return office.icon }
        switch ext {
        case "csv", "tsv": return "tablecells"
        case "md", "txt": return "doc.text"
        case "json", "xml", "yml", "yaml": return "curlybraces"
        case "html", "htm": return "globe"
        default: return "chevron.left.forwardslash.chevron.right"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(file.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
            if file.isComplete {
                Button {
                    if office != nil {
                        if let url = officeFile() { quickLook = SharedFile(url: url) }
                    } else {
                        showPreview = true
                    }
                } label: {
                    Image(systemName: "eye")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.pressable)
                Button {
                    let url = office != nil ? officeFile() : FileExporter.write(file.content, name: file.name)
                    if let url { shareItem = SharedFile(url: url) }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.background)
                        .frame(width: 36, height: 36)
                        .background(Theme.textPrimary, in: Circle())
                }
                .buttonStyle(.pressable)
            } else {
                ProgressView()
            }
        }
        .padding(12)
        .background(Theme.composer, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
        .sheet(isPresented: $showPreview) {
            NavigationStack {
                ScrollView([.vertical, .horizontal]) {
                    Text(file.content)
                        .font(.system(size: 13, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Theme.codeBackground)
                .navigationTitle(file.name)
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(item: $quickLook) { item in
            QuickLookSheet(url: item.url).ignoresSafeArea()
        }
    }
}

// MARK: - Sharing helpers

struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

enum FileExporter {
    /// Writes text to a temporary file with a safe name and returns its URL.
    static func write(_ content: String, name: String) -> URL? {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe.isEmpty ? "file.txt" : safe)
        do {
            // CSV gets a BOM so Excel shows Thai text correctly.
            if (safe as NSString).pathExtension.lowercased() == "csv" {
                var data = Data([0xEF, 0xBB, 0xBF])
                data.append(Data(content.utf8))
                try data.write(to: url, options: .atomic)
            } else {
                try content.write(to: url, atomically: true, encoding: .utf8)
            }
            return url
        } catch {
            return nil
        }
    }

    /// Renders a reply as a PDF (A4 width, one long page) using a print-friendly layout.
    @MainActor
    static func pdf(for text: String, title: String) -> URL? {
        let content = PrintableMarkdown(title: title, text: ArtifactParser.stripArtifacts(text))
            .frame(width: 595)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        let name = title.isEmpty ? "Clay" : title
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(String(safe.prefix(60)) + ".pdf")
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            ok = true
        }
        return ok ? url : nil
    }
}

/// Markdown laid out without scroll views so it renders cleanly into a PDF.
struct PrintableMarkdown: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color.black)
                    .padding(.bottom, 4)
            }
            ForEach(MarkdownParser.parse(text)) { block in
                blockView(block.kind)
            }
            Text(tr("สร้างด้วย Clay"))
                .font(.caption2)
                .foregroundStyle(Color.gray)
                .padding(.top, 12)
        }
        .padding(40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ kind: MDBlock.Kind) -> some View {
        switch kind {
        case .heading(let level, let t):
            Text(MarkdownParser.inline(t))
                .font(.system(size: level <= 1 ? 19 : (level == 2 ? 17 : 15), weight: .bold))
                .foregroundStyle(Color.black)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph(let t):
            Text(MarkdownParser.inline(t))
                .font(.system(size: 13))
                .foregroundStyle(Color.black)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case .listItem(let marker, let t, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).font(.system(size: 13)).foregroundStyle(Color.gray)
                Text(MarkdownParser.inline(t))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.black)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 16)
        case .quote(let t):
            Text(MarkdownParser.inline(t))
                .font(.system(size: 13).italic())
                .foregroundStyle(Color.gray)
                .padding(.leading, 10)
                .fixedSize(horizontal: false, vertical: true)
        case .code(_, let code):
            Text(code)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color.black)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(white: 0.95))
                .fixedSize(horizontal: false, vertical: true)
        case .table(let rows):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    Text(row.joined(separator: "  |  "))
                        .font(.system(size: 12, weight: index == 0 ? .semibold : .regular))
                        .foregroundStyle(Color.black)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .rule:
            Rectangle().fill(Color(white: 0.85)).frame(height: 1)
        }
    }
}
