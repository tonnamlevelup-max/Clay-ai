import SwiftUI
import Combine
import UIKit

struct MessageView: View {
    let message: ChatMessage
    let isStreaming: Bool
    let isLast: Bool
    let canAct: Bool
    var onRegenerate: () -> Void
    var onEdit: () -> Void
    var onOpenArtifact: (Artifact) -> Void = { _ in }
    var skillLabel: String? = nil
    var onReact: (String?) -> Void = { _ in }
    var onSelectVariant: (Int) -> Void = { _ in }
    var findHighlight: FindHighlight = .none

    @ObservedObject private var speaker = Speaker.shared
    @EnvironmentObject private var chatStore: ChatStore
    @State private var pdfShare: SharedFile?

    private func exportPDF() {
        let firstLine = message.text
            .split(separator: "\n")
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("<") }
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "#* ")) } ?? "Clay"
        if let url = FileExporter.pdf(for: message.text, title: String(firstLine.prefix(60))) {
            pdfShare = SharedFile(url: url)
        }
    }
    @Environment(\.chatTheme) private var chatTheme

    var body: some View {
        Group {
            if message.role == .user {
                userMessage
                    .modifier(EntranceEffect(isNew: Date().timeIntervalSince(message.createdAt) < 1.2))
            } else {
                assistantMessage
            }
        }
        .padding(findHighlight == .none ? 0 : 6)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(findHighlight == .current ? Color.yellow.opacity(0.22)
                      : (findHighlight == .match ? Color.yellow.opacity(0.08) : Color.clear))
        )
        .animation(Theme.quick, value: findHighlight)
    }

    // MARK: User

    private var userMessage: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 6) {
                if let skillLabel = skillLabel {
                    Text(skillLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Theme.userBubble.opacity(0.6), in: Capsule())
                }
                if !message.images.isEmpty {
                    ImageStrip(images: message.images, alignTrailing: true)
                }
                ForEach(message.files) { file in
                    FileChip(file: file)
                }
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(chatTheme.userText)
                        .lineSpacing(2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(chatTheme.userBubble)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = message.text
                            } label: {
                                Label(tr("คัดลอก"), systemImage: "doc.on.doc")
                            }
                            if canAct {
                                Button(action: onEdit) {
                                    Label(tr("แก้ไขแล้วส่งใหม่"), systemImage: "pencil")
                                }
                            }
                        }
                }
            }
        }
    }

    // MARK: Assistant

    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !message.searchQueries.isEmpty {
                SearchStatusView(queries: message.searchQueries,
                                 isActive: isStreaming && message.text.isEmpty)
            }

            if !message.thinking.isEmpty {
                ThinkingView(text: message.thinking, isActive: isStreaming && message.text.isEmpty)
            }

            if message.isError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(message.text)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous))
            } else if message.text.isEmpty && isStreaming {
                if chatStore.compactingID != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(tr("กำลังสรุปข้อความเก่าเพื่อให้คุยต่อได้ยาวๆ…"))
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 6)
                } else if message.thinking.isEmpty {
                    if FX.enabled {
                        ClayThinking().padding(.vertical, 6)
                    } else {
                        TypingIndicator().padding(.vertical, 6)
                    }
                }
            } else {
                SmoothStream(text: message.text, streaming: isStreaming) { shownText in
                    MessageBodyView(text: shownText, messageID: message.id,
                                    actionResults: message.actionResults, isStreaming: isStreaming,
                                    onOpenArtifact: onOpenArtifact)
                }
                    .contentShape(Rectangle())
                    .contextMenu {
                        if !isStreaming {
                            Button {
                                UIPasteboard.general.string = message.text
                            } label: {
                                Label(tr("คัดลอก"), systemImage: "doc.on.doc")
                            }
                            Button {
                                exportPDF()
                            } label: {
                                Label(tr("ส่งออกเป็น PDF"), systemImage: "doc.richtext")
                            }
                        }
                    }
            }


            if !message.sources.isEmpty && !isStreaming {
                SourcesView(sources: message.sources)
            }

            if !isStreaming {
                actionBar
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(Theme.quick, value: isStreaming)
        .sheet(item: $pdfShare) { item in
            ShareSheet(items: [item.url])
                .presentationDetents([.medium, .large])
        }
    }

    private var actionBar: some View {
        HStack(spacing: 4) {
            if message.variants.count > 1 {
                HStack(spacing: 2) {
                    Button {
                        onSelectVariant(message.variantIndex - 1)
                    } label: {
                        Image(systemName: "chevron.left").actionIcon()
                    }
                    .disabled(message.variantIndex == 0 || !canAct)
                    Text("\(message.variantIndex + 1)/\(message.variants.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                    Button {
                        onSelectVariant(message.variantIndex + 1)
                    } label: {
                        Image(systemName: "chevron.right").actionIcon()
                    }
                    .disabled(message.variantIndex >= message.variants.count - 1 || !canAct)
                }
                .padding(.trailing, 4)
            }
            if !message.isError {
                CopyButton(text: message.text)
                ShareLink(item: message.text) {
                    Image(systemName: "square.and.arrow.up")
                        .actionIcon()
                }
                Button {
                    speaker.toggle(id: message.id, text: message.text)
                } label: {
                    Image(systemName: speaker.speakingID == message.id ? "stop.fill" : "play")
                        .contentTransition(.symbolEffect(.replace))
                        .actionIcon()
                }
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onReact(message.reaction == "👍" ? nil : "👍")
                } label: {
                    Image(systemName: message.reaction == "👍" ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .contentTransition(.symbolEffect(.replace))
                        .actionIcon(active: message.reaction == "👍")
                }
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onReact(message.reaction == "👎" ? nil : "👎")
                } label: {
                    Image(systemName: message.reaction == "👎" ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .contentTransition(.symbolEffect(.replace))
                        .actionIcon(active: message.reaction == "👎")
                }
            }
            if isLast && canAct {
                Button(action: onRegenerate) {
                    Image(systemName: "arrow.clockwise")
                        .actionIcon()
                }
            }
            Spacer()
            if !message.modelName.isEmpty {
                Text(message.modelName)
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.pressable)
        .padding(.leading, -8)
    }
}

private extension View {
    func actionIcon(active: Bool = false) -> some View {
        self
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
            .frame(width: 38, height: 32)
            .contentShape(Rectangle())
    }
}

struct CopyButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { withAnimation { copied = false } }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
                .actionIcon()
        }
    }
}

// MARK: - Thinking

struct ThinkingView: View {
    let text: String
    let isActive: Bool
    @State private var expanded = false

    /// One-line headline: the latest **bold title** in the summary, else the latest sentence.
    private var headline: String {
        var latest = ""
        var searchStart = text.startIndex
        while let open = text.range(of: "**", range: searchStart..<text.endIndex),
              let close = text.range(of: "**", range: open.upperBound..<text.endIndex) {
            let candidate = text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty && candidate.count < 120 { latest = candidate }
            searchStart = close.upperBound
        }
        if !latest.isEmpty { return latest }

        let cleaned = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        let sentences = cleaned.components(separatedBy: CharacterSet(charactersIn: ".!?。"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 3 }
        let pick = isActive ? (sentences.last ?? cleaned) : (sentences.first ?? cleaned)
        return pick.isEmpty ? tr("กำลังคิด") : pick
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    if isActive {
                        ThinkingDots()
                            .frame(width: 22)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 22)
                    }
                    Text(isActive ? headline : trf("คิดเสร็จแล้ว · %@", headline))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .animation(.easeInOut(duration: 0.25), value: headline)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                HStack(alignment: .top, spacing: 12) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Theme.divider)
                        .frame(width: 2)
                        .padding(.leading, 10)
                    MarkdownView(text: text)
                        .font(.footnote)
                        .opacity(0.75)
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
    }
}

/// Three small accent dots that pulse in turn while the model is thinking.
struct ThinkingDots: View {
    @State private var phase = 0
    @Environment(\.chatTheme) private var chatTheme
    private let timer = Timer.publish(every: 0.3, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(chatTheme.accent)
                    .frame(width: 5, height: 5)
                    .offset(y: phase == i ? -3 : 0)
                    .opacity(phase == i ? 1 : 0.45)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: phase)
        .onReceive(timer) { _ in phase = (phase + 1) % 3 }
    }
}

// MARK: - Typing indicator

struct TypingIndicator: View {
    @State private var breathe = false
    @Environment(\.chatTheme) private var chatTheme

    var body: some View {
        Circle()
            .fill(chatTheme.accent)
            .frame(width: 10, height: 10)
            .scaleEffect(breathe ? 1 : 0.55)
            .opacity(breathe ? 1 : 0.5)
            .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: breathe)
            .onAppear { breathe = true }
            .frame(height: 22, alignment: .leading)
    }
}

// MARK: - Images

struct ImageStrip: View {
    let images: [ImageAttachment]
    var alignTrailing: Bool = false
    @State private var viewing: ImageAttachment?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(images) { att in
                if let ui = ImageStore.image(for: att) {
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(width: images.count == 1 ? 200 : 110, height: images.count == 1 ? 200 : 110)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onTapGesture { viewing = att }
                }
            }
        }
        .fullScreenCover(item: $viewing) { att in
            ImageViewer(attachment: att)
        }
    }
}

struct ImageViewer: View {
    let attachment: ImageAttachment
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let ui = ImageStore.image(for: attachment) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale = max(1, $0) }
                            .onEnded { _ in withAnimation { scale = 1 } }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.25))
                    .padding()
            }
        }
    }
}


// MARK: - Files, search and sources

struct FileChip: View {
    let file: FileAttachment

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(file.isPDF ? Color.red.opacity(0.85) : Theme.accent.opacity(0.85))
                Image(systemName: file.isPDF ? "doc.richtext" : "doc.plaintext")
                    .foregroundStyle(.white)
                    .font(.system(size: 15, weight: .semibold))
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.displayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(8)
        .padding(.trailing, 6)
        .frame(maxWidth: 260, alignment: .leading)
        .background(Theme.composer)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
    }
}

struct SearchStatusView: View {
    let queries: [String]
    let isActive: Bool
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.system(size: 13))
                    Text(isActive ? tr("กำลังค้นหาเว็บ…") : trf("ค้นหาเว็บ %@ ครั้ง", queries.count))
                        .font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Spacer()
                }
                .foregroundStyle(Theme.textSecondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded || isActive {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(queries, id: \.self) { q in
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11))
                            Text(q)
                                .font(.footnote)
                                .lineLimit(2)
                        }
                        .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.leading, 4)
            }
        }
    }
}

struct SourcesView: View {
    let sources: [SourceLink]
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tr("แหล่งข้อมูล"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(sources.prefix(12).enumerated()), id: \.offset) { index, source in
                        Button {
                            if let url = URL(string: source.url) { openURL(url) }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(index + 1). \(source.host)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                                    .lineLimit(1)
                                Text(source.title)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(10)
                            .frame(width: 180, height: 62, alignment: .topLeading)
                            .background(Theme.composer)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.composerBorder, lineWidth: Theme.hairline))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}


enum FindHighlight: Equatable {
    case none, match, current
}
