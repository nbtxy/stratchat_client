import Foundation

public struct Attachment: Codable, Sendable {
    struct Thumbnail: Codable, Sendable {
        let key: String
        let size: Int
    }
    public let key: String
    public let name: String
    public let size: Int
    var thumbnail: Thumbnail?
    public var duration: Int?

    public var previewFile: Attachment? {
        guard let thumbnail, thumbnail.key == key + ".thumb.jpg",
              (1...96 * 1024).contains(thumbnail.size) else { return nil }
        return Attachment(key: thumbnail.key, name: "preview.jpg", size: thumbnail.size)
    }

    var isMedia: Bool {
        switch MessageInteraction(file: self) {
        case .image, .audio, .video: true
        default: false
        }
    }
}

private func uploadAttachment(_ file: URL, to url: URL) async throws {
    var request = URLRequest(url: url)
    request.httpMethod = "PUT"
    let (_, response) = try await URLSession.shared.upload(for: request, fromFile: file)
    guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status)
    else { throw URLError(.badServerResponse) }
}

extension StratChatStore {
    public func sendFile(_ url: URL, in cid: String, temporary: Bool = false) {
        let access = url.startAccessingSecurityScopedResource()
        let name = url.lastPathComponent
        func releaseFile() {
            if access { url.stopAccessingSecurityScopedResource() }
            if temporary { try? FileManager.default.removeItem(at: url) }
        }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0,
            size <= 50 * 1024 * 1024
        else {
            releaseFile()
            notice = tr("ui.chooseANonemptyFileUpTo")
            return
        }
        guard let cache = mediaCache else { releaseFile(); return }
        Task {
            let preview = await Task.detached(priority: .userInitiated) {
                await MediaPreview.generate(url)
            }.value
            guard self.mediaCache === cache else { releaseFile(); return }
            var file: [String: Any] = ["conversation_id": cid, "name": name, "size": size]
            if let jpeg = preview.jpeg { file["thumbnail_size"] = jpeg.count }
            request(["type": "media_upload", "file": file]) { data in
                guard let raw = data?["url"] as? String, let signed = URL(string: raw),
                      let key = data?["key"] as? String, self.mediaCache === cache
                else { releaseFile(); return }
                let thumb = data?["thumbnail"] as? [String: Any]
                Task { @MainActor in
                    defer { releaseFile() }
                    do {
                        var attachment = Attachment(key: key, name: name, size: size, duration: preview.duration)
                        async let original: Void = uploadAttachment(url, to: signed)
                        if let jpeg = preview.jpeg, let raw = thumb?["url"] as? String,
                           let target = URL(string: raw), let thumbKey = thumb?["key"] as? String,
                           thumbKey == key + ".thumb.jpg" {
                            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                            defer { try? FileManager.default.removeItem(at: path) }
                            try jpeg.write(to: path)
                            try await uploadAttachment(path, to: target)
                            await cache.store(path, key: thumbKey, size: jpeg.count)
                            attachment.thumbnail = .init(key: thumbKey, size: jpeg.count)
                        }
                        try await original
                        guard self.mediaCache === cache else { return }
                        if attachment.isMedia { await cache.store(url, key: key, size: size) }
                        guard self.mediaCache === cache else { return }
                        let metadata = try JSONEncoder().encode(attachment)
                        self.dispatch([
                            "type": "send_message", "conversation_id": cid, "msg_type": "media",
                            "metadata_json": String(decoding: metadata, as: UTF8.self),
                            "content": MessageInteraction(file: attachment).mediaLabel ?? name,
                        ])
                    } catch { self.notice = tr("ui.uploadFailedArg", error.localizedDescription) }
                }
            }
        }
    }
}
