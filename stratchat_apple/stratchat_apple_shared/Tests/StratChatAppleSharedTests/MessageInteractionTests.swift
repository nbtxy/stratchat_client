import Foundation
import Testing

@testable import StratChatAppleShared

private func interaction(_ type: String, _ content: String, _ meta: String? = nil)
  -> MessageInteraction
{
  MessageInteraction(
    ChatMessageItem(
      seq: 1, message_id: "m", client_msg_id: "c", conversation_id: "room",
      sender_id: "user", sender_type: "user", type: type, content: content, metadata_json: meta,
      created_at: 0, delivery_state: "sent"))
}

@Test func linkMessagesOnlyOpenStandaloneWebURLs() {
  guard case .link(let url) = interaction("text", " https://example.org/a ") else {
    Issue.record("Expected a web link")
    return
  }
  #expect(url.host == "example.org")
  for text in [
    "Read https://example.org", "file:///private/file", "javascript:alert(1)", "https://",
  ] {
    guard case .text = interaction("text", text) else {
      Issue.record("Unexpected link for \(text)")
      continue
    }
  }
  guard case .notice = interaction("system", "https://example.org") else {
    Issue.record("System event was actionable")
    return
  }
}

@Test func mediaUsesAttachmentMetadata() throws {
  func media(_ name: String) throws -> MessageInteraction {
    let data = try JSONEncoder().encode(Attachment(key: "key", name: name, size: 1024))
    return interaction("media", "ignored", String(decoding: data, as: UTF8.self))
  }
  guard case .image = try media("photo.JPG"), case .audio = try media("voice.m4a"),
    case .video = try media("video.mp4"), case .file = try media("document.pdf"),
    case .notice = interaction("media", "abc.jpg", "{}")
  else {
    Issue.record("Incorrect media type")
    return
  }
}

@Test func mediaSummariesHideFileNamesExceptDocuments() throws {
  for name in ["private.png", "private.MOV", "private.m4a", "private.wav", "private.pdf"] {
    let attachment = Attachment(key: "opaque", name: name, size: 512)
    let data = try JSONEncoder().encode(attachment)
    let item = ChatMessageItem(
      seq: 1, message_id: "m", client_msg_id: "c", conversation_id: "room",
      sender_id: "user", sender_type: "user", type: "media", content: name,
      metadata_json: String(decoding: data, as: UTF8.self), created_at: 0, delivery_state: "sent")
    if name.hasSuffix(".pdf") {
      #expect(item.quoteSummary == name)
    } else {
      #expect(item.quoteSummary == MessageInteraction(file: attachment).mediaLabel)
      #expect(!item.quoteSummary.contains("private"))
    }
  }
}
