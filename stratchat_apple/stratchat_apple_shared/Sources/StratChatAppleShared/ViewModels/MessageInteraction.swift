import Foundation
import UniformTypeIdentifiers

public enum MessageInteraction {
  case text
  case link(URL)
  case image(Attachment)
  case audio(Attachment)
  case video(Attachment)
  case file(Attachment)
  case notice

  public init(_ message: ChatMessageItem) {
    switch message.type {
    case "text", "markdown":
      let value = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
      if !value.contains(where: { $0.isWhitespace }),
        let url = URL(string: value, encodingInvalidCharacters: false),
        ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false
      {
        self = .link(url)
      } else {
        self = .text
      }
    case "media":
      guard let metadata = message.metadata_json,
        let file = try? JSONDecoder().decode(Attachment.self, from: Data(metadata.utf8)),
        !file.key.isEmpty, !file.name.isEmpty, file.size > 0
      else {
        self = .notice
        return
      }
      self.init(file: file)
    default: self = .notice
    }
  }

  public init(file: Attachment) {
    let type = UTType(filenameExtension: (file.name as NSString).pathExtension.lowercased())
    if type?.conforms(to: .image) == true {
      self = .image(file)
    } else if type?.conforms(to: .audio) == true {
      self = .audio(file)
    } else if type?.conforms(to: .movie) == true {
      self = .video(file)
    } else {
      self = .file(file)
    }
  }

  public var mediaLabel: String? {
    switch self {
    case .image: "[" + tr("ui.image") + "]"
    case .video: "[" + tr("ui.video") + "]"
    case .audio: "[" + tr("ui.voiceMessage").trimmed + "]"
    default: nil
    }
  }

  public var attachment: Attachment? {
    switch self {
    case .image(let file), .audio(let file), .video(let file), .file(let file): file
    default: nil
    }
  }
}

extension ChatMessageItem {
  public var quoteSummary: String {
    MessageInteraction(self).mediaLabel ?? String(content.prefix(100))
  }
}
