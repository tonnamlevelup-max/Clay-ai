import Foundation
import SwiftUI

/// Makes pictures from text: Pollinations (free key) or Gemini image models (needs billing on the Gemini key).
enum ImageGenerator {
    enum Provider: String, CaseIterable {
        case pollinations, gemini
        var label: String { self == .pollinations ? "Pollinations" : "Gemini" }
    }

    static var provider: Provider {
        get { Provider(rawValue: UserDefaults.standard.string(forKey: "imageProvider") ?? "") ?? .pollinations }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "imageProvider") }
    }

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "imageGenEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "imageGenEnabled") }
    }

    static var pollinationsModel: String {
        get { UserDefaults.standard.string(forKey: "pollinationsModel") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "pollinationsModel") }
    }

    static let pollinationsModels: [(id: String, label: String)] = [
        ("", "Z-Image Turbo (default)"),
        ("black-forest-labs/flux.1-schnell", "Flux Schnell"),
    ]

    static var pollinationsKey: String { Keychain.get("pollinationsKey") }

    struct Size {
        let width: Int, height: Int
        static func from(_ s: String?) -> Size {
            switch (s ?? "").lowercased() {
            case "portrait", "tall", "story", "9:16", "3:4": return Size(width: 768, height: 1152)
            case "landscape", "wide", "16:9", "4:3": return Size(width: 1152, height: 768)
            default: return Size(width: 1024, height: 1024)
            }
        }
        var aspect: String { width == height ? "1:1" : (width > height ? "16:9" : "9:16") }
    }

    enum GenError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    /// Returns the saved image.
    static func generate(prompt: String, size: Size, geminiKey: String) async throws -> ImageAttachment {
        let data: Data
        switch provider {
        case .pollinations: data = try await pollinations(prompt: prompt, size: size)
        case .gemini: data = try await gemini(prompt: prompt, size: size, key: geminiKey)
        }
        guard UIImage(data: data) != nil, let saved = ImageStore.save(imageData: data) else {
            throw GenError.message(tr("ได้ข้อมูลที่ไม่ใช่รูปภาพกลับมา"))
        }
        return saved
    }

    // MARK: Editing an existing picture

    static let pollinationsEditModel = "microsoft/mai-image-2.7-flash"

    /// Edits a picture. Tries Pollinations first (sending the photo directly, never through a public link), then Gemini.
    /// Returns the saved result and which service made it.
    static func edit(imageData: Data, instruction: String, geminiKey: String) async throws -> (ImageAttachment, String) {
        // Send a reasonably small JPEG.
        guard let ui = UIImage(data: imageData), let jpeg = ui.resized(maxDimension: 1280).jpegData(compressionQuality: 0.85) else {
            throw GenError.message(tr("อ่านรูปต้นฉบับไม่ได้"))
        }
        var problems: [String] = []
        let order: [Provider] = provider == .gemini ? [.gemini, .pollinations] : [.pollinations, .gemini]
        for p in order {
            do {
                switch p {
                case .pollinations:
                    guard !pollinationsKey.isEmpty else { continue }
                    let out = try await pollinationsEdit(jpeg: jpeg, instruction: instruction)
                    guard let saved = ImageStore.save(imageData: out) else { throw GenError.message(tr("ได้ข้อมูลที่ไม่ใช่รูปภาพกลับมา")) }
                    return (saved, "Pollinations · MAI Image")
                case .gemini:
                    guard !geminiKey.isEmpty else { continue }
                    let out = try await geminiEdit(jpeg: jpeg, instruction: instruction, key: geminiKey)
                    guard let saved = ImageStore.save(imageData: out) else { throw GenError.message(tr("ได้ข้อมูลที่ไม่ใช่รูปภาพกลับมา")) }
                    return (saved, "Gemini")
                }
            } catch {
                problems.append(p.label + ": " + error.localizedDescription)
            }
        }
        if problems.isEmpty { throw GenError.message(tr("ยังไม่ได้ใส่ key สำหรับแก้รูป (ตั้งค่า → สร้างรูปภาพ)")) }
        throw GenError.message(tr("แก้รูปไม่สำเร็จ") + "\n" + problems.joined(separator: "\n"))
    }

    /// OpenAI-style edit endpoint: the photo goes in the request body (multipart), not as a public URL.
    private static func pollinationsEdit(jpeg: Data, instruction: String) async throws -> Data {
        guard let url = URL(string: "https://gen.pollinations.ai/v1/images/edits") else { throw GenError.message("Bad URL") }
        let boundary = "clay-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", pollinationsEditModel)
        field("prompt", instruction)
        field("n", "1")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"image.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpeg)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue("Bearer \(pollinationsKey)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let type = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
        if code == 200, type.hasPrefix("image/") { return data }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else {
            let msg = ((obj?["error"] as? [String: Any])?["message"] as? String) ?? (obj?["error"] as? String) ?? String(data: data, encoding: .utf8)?.prefix(200).description ?? ""
            if code == 404 || code == 405 || code == 415 {
                throw GenError.message(tr("Pollinations ยังไม่รองรับการส่งรูปไปแก้โดยตรง"))
            }
            if code == 402 || code == 429 { throw GenError.message(tr("Pollinations: เครดิตหรือโควตาหมด ลองใหม่ภายหลัง") + " (\(code))") }
            throw GenError.message("\(code): \(msg)")
        }
        let first = (obj?["data"] as? [[String: Any]])?.first
        if let b64 = first?["b64_json"] as? String, let img = Data(base64Encoded: b64) { return img }
        if let link = first?["url"] as? String, let u = URL(string: link) {
            let (img, _) = try await URLSession.shared.data(from: u)
            return img
        }
        throw GenError.message(tr("Pollinations ไม่ได้ส่งรูปกลับมา"))
    }

    private static func geminiEdit(jpeg: Data, instruction: String, key: String) async throws -> Data {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-image:generateContent") else {
            throw GenError.message("Bad URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 180
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "contents": [["parts": [
                ["inlineData": ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()]],
                ["text": instruction],
            ]]],
            "generationConfig": ["responseModalities": ["TEXT", "IMAGE"]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        return try parseGemini(data: data, code: (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func parseGemini(data: Data, code: Int) throws -> Data {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else {
            let msg = (obj?["error"] as? [String: Any])?["message"] as? String ?? ""
            if code == 429 || msg.lowercased().contains("quota") {
                throw GenError.message(tr("Gemini key แบบฟรีสร้างรูปไม่ได้ ต้องเปิด Billing ใน Google AI Studio ก่อน หรือเปลี่ยนไปใช้ Pollinations"))
            }
            throw GenError.message("Gemini \(code): \(msg.prefix(200))")
        }
        let parts = ((obj?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        for p in parts {
            if let inline = (p["inlineData"] ?? p["inline_data"]) as? [String: Any],
               let b64 = inline["data"] as? String, let img = Data(base64Encoded: b64) {
                return img
            }
        }
        throw GenError.message(tr("Gemini ไม่ได้ส่งรูปกลับมา ลองเปลี่ยนคำอธิบาย"))
    }

    private static func pollinations(prompt: String, size: Size) async throws -> Data {
        let key = pollinationsKey
        guard !key.isEmpty else { throw GenError.message(tr("ยังไม่ได้ใส่ Pollinations API key (ตั้งค่า → สร้างรูปภาพ)")) }
        let encoded = prompt.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#&%+"))) ?? ""
        var comps = URLComponents(string: "https://gen.pollinations.ai/image/" + encoded)
        var items = [
            URLQueryItem(name: "width", value: String(size.width)),
            URLQueryItem(name: "height", value: String(size.height)),
            URLQueryItem(name: "seed", value: String(Int.random(in: 1...999_999))),
        ]
        if !pollinationsModel.isEmpty { items.append(URLQueryItem(name: "model", value: pollinationsModel)) }
        comps?.queryItems = items
        guard let url = comps?.url else { throw GenError.message("Bad prompt") }
        var req = URLRequest(url: url)
        req.timeoutInterval = 120
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let msg = String(data: data, encoding: .utf8)?.prefix(200) ?? ""
            if code == 401 || code == 403 { throw GenError.message(tr("Pollinations API key ใช้ไม่ได้") + " (\(code))") }
            if code == 402 || code == 429 { throw GenError.message(tr("Pollinations: เครดิตหรือโควตาหมด ลองใหม่ภายหลัง") + " (\(code))") }
            throw GenError.message("Pollinations \(code): \(msg)")
        }
        return data
    }

    private static func gemini(prompt: String, size: Size, key: String) async throws -> Data {
        guard !key.isEmpty else { throw GenError.message(tr("ยังไม่ได้ใส่ Gemini API key")) }
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.1-flash-image:generateContent") else {
            throw GenError.message("Bad URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["responseModalities": ["TEXT", "IMAGE"], "imageConfig": ["aspectRatio": size.aspect]],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else {
            let msg = (obj?["error"] as? [String: Any])?["message"] as? String ?? ""
            if code == 429 || msg.lowercased().contains("quota") {
                throw GenError.message(tr("Gemini key แบบฟรีสร้างรูปไม่ได้ ต้องเปิด Billing ใน Google AI Studio ก่อน หรือเปลี่ยนไปใช้ Pollinations"))
            }
            throw GenError.message("Gemini \(code): \(msg.prefix(200))")
        }
        let parts = ((obj?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        for p in parts {
            if let inline = (p["inlineData"] ?? p["inline_data"]) as? [String: Any],
               let b64 = inline["data"] as? String, let img = Data(base64Encoded: b64) {
                return img
            }
        }
        throw GenError.message(tr("Gemini ไม่ได้ส่งรูปกลับมา ลองเปลี่ยนคำอธิบาย"))
    }
}

enum ImagePrompt {
    static let instructions = """
    Editing pictures: when the user sends a photo (or refers to a picture from earlier in the chat) and asks to change it (new background, different style, remove or add something, recolor, make it a cartoon, etc.), use
    <action type="image.edit" ref="1">a clear English instruction describing the change, and what to keep the same</action>
    ref="1" is the most recent picture in the chat, "2" the one before it. Write one short sentence before the tag. Don't change people's identity or make deceptive edits of real people.

    Creating pictures: when the user asks you to draw, paint, generate or make a picture, photo, illustration, logo, icon, wallpaper, poster or avatar, create it with
    <action type="image" size="square|portrait|landscape">a detailed English description of the picture: subject, style, colors, lighting, composition, mood</action>
    Write one short sentence before the tag in the user's language. The picture appears under your message. Use one tag per picture (at most 4). Always write the description in English even if the user writes in another language, and keep any text that must appear in the picture in quotes. Don't use this for charts or diagrams (draw those as visuals). Don't make pictures of real people's faces, sexual content or anything harmful.
    """

    static let words = ["แก้รูป", "เปลี่ยนพื้นหลัง", "ลบพื้นหลัง", "ตกแต่งรูป", "edit the", "background",
                        "วาด", "รูป", "ภาพ", "โลโก้", "ไอคอน", "วอลเปเปอร์", "โปสเตอร์", "อวตาร", "ภาพประกอบ",
                        "draw", "paint", "picture", "image", "photo", "illustration", "logo", "icon", "wallpaper", "poster", "avatar", "generate an", "render"]
}

// MARK: - Settings page

struct ImageGenSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @AppStorage("imageGenEnabled") private var enabled = true
    @AppStorage("imageProvider") private var provider = "pollinations"
    @AppStorage("pollinationsModel") private var model = ""
    @State private var key = ""
    @State private var saved = !ImageGenerator.pollinationsKey.isEmpty
    @State private var testing = false
    @State private var testImage: UIImage?
    @State private var error: String?

    var body: some View {
        SettingsPage(title: tr("สร้างรูปภาพ")) {
            Section {
                Toggle(isOn: $enabled) {
                    SettingLabel(title: tr("สร้างรูปภาพ"), detail: tr("พิมพ์สั่งให้ Clay วาดรูป โลโก้ หรือภาพประกอบในแชตได้"), icon: "photo.on.rectangle.angled")
                }
            }
            if enabled {
                Section {
                    Picker(tr("ผู้ให้บริการ"), selection: $provider) {
                        Text("Pollinations").tag("pollinations")
                        Text("Gemini").tag("gemini")
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(provider == "gemini"
                         ? tr("Gemini สร้างรูปได้เฉพาะ key ที่เปิด Billing แล้ว (ประมาณ $0.05 ต่อรูป) key แบบฟรีจะใช้ไม่ได้")
                         : tr("Pollinations ใช้ key ฟรีจาก enter.pollinations.ai ข้อความที่สั่งวาดจะถูกส่งไปที่ Pollinations"))
                }
                if provider == "pollinations" {
                    Section {
                        SecureField(saved ? tr("บันทึกแล้ว · วาง key ใหม่เพื่อเปลี่ยน") : "sk_…", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(tr("บันทึก key")) {
                            Keychain.set(key.trimmingCharacters(in: .whitespacesAndNewlines), for: "pollinationsKey")
                            saved = !key.isEmpty
                            key = ""
                        }
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                        if saved {
                            Button(tr("ลบ key"), role: .destructive) {
                                Keychain.set("", for: "pollinationsKey")
                                saved = false
                            }
                        }
                        Picker(tr("โมเดล"), selection: $model) {
                            ForEach(ImageGenerator.pollinationsModels.indices, id: \.self) { i in
                                Text(ImageGenerator.pollinationsModels[i].label).tag(ImageGenerator.pollinationsModels[i].id)
                            }
                        }
                    } header: {
                        Text("Pollinations API key")
                    } footer: {
                        Text(tr("key เก็บใน Keychain ของเครื่องนี้เท่านั้น"))
                    }
                }
                Section {
                    Button {
                        testing = true
                        error = nil
                        Task {
                            do {
                                let img = try await ImageGenerator.generate(prompt: "a small cute clay figurine of a cat, soft studio light, pastel background",
                                                                            size: .from("square"), geminiKey: settings.apiKey(for: .gemini))
                                testImage = ImageStore.image(for: img)
                            } catch {
                                self.error = error.localizedDescription
                            }
                            testing = false
                        }
                    } label: {
                        HStack {
                            Label(tr("ทดลองสร้างรูป"), systemImage: "wand.and.stars")
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing)
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    if let testImage {
                        Image(uiImage: testImage).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
    }
}
