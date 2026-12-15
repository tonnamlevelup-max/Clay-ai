import UIKit

/// Things shared from other apps through the Clay share extension (see ShareExtension/).
enum SharedInbox {
    struct Payload: Codable {
        struct Blob: Codable { var name: String; var data: Data }
        var text: String = ""
        var images: [Data] = []
        var files: [Blob] = []
        var date = Date()
    }

    private static let name = UIPasteboard.Name("app.mali.chat.share")
    private static let type = "app.mali.chat.share-payload"

    private static var board: UIPasteboard? { UIPasteboard(name: name, create: false) }

    static var hasPending: Bool {
        board?.contains(pasteboardTypes: [type]) ?? false
    }

    /// Returns what was shared (if it's recent) and clears it so it's used once.
    static func take() -> Payload? {
        guard let pb = board, let data = pb.data(forPasteboardType: type) else { return nil }
        pb.items = []
        guard let p = try? JSONDecoder().decode(Payload.self, from: data),
              Date().timeIntervalSince(p.date) < 15 * 60 else { return nil }
        return p
    }
}
