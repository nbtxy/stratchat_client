import Foundation

public struct MessageMetadata: Decodable {
  public let reply_to: String?
  public let quote: String?
  public let mentions: [String]?
  public let private_mention: Bool?

  public var isPrivateMention: Bool {
    if private_mention == true { return true }
    if let mentions, !mentions.isEmpty, !mentions.contains("all") { return true }
    return false
  }

  public static func decode(_ raw: String?) -> MessageMetadata? {
    guard let raw, !raw.isEmpty else { return nil }
    return try? JSONDecoder().decode(MessageMetadata.self, from: Data(raw.utf8))
  }
}

public struct MentionTarget: Identifiable, Equatable, Sendable {
  public let id: String
  public let displayName: String
  public let avatarURL: String?
  public let principalType: String?
  public let isAll: Bool

  public init(
    id: String, displayName: String, avatarURL: String? = nil, principalType: String? = nil,
    isAll: Bool = false
  ) {
    self.id = id
    self.displayName = displayName
    self.avatarURL = avatarURL
    self.principalType = principalType
    self.isAll = isAll
  }
}

public struct ActiveMention: Equatable, Sendable {
  public let start: String.Index
  public let end: String.Index
  public let query: String
}

public enum MentionHelper {
  private static let allTokens = ["所有人", "all"]

  public static func activeQuery(in text: String, cursorUTF16: Int? = nil) -> ActiveMention? {
    let endIndex: String.Index
    if let cursorUTF16 {
      let clamped = max(0, min(cursorUTF16, text.utf16.count))
      endIndex = String.Index(utf16Offset: clamped, in: text)
    } else {
      endIndex = text.endIndex
    }
    let prefix = text[..<endIndex]
    guard let atIndex = prefix.lastIndex(of: "@") else { return nil }
    if atIndex > text.startIndex {
      let prev = text[text.index(before: atIndex)]
      if !prev.isWhitespace { return nil }
    }
    let afterAt = text.index(after: atIndex)
    let querySub = text[afterAt..<endIndex]
    if querySub.contains(where: { $0.isWhitespace || $0 == "@" }) {
      return nil
    }
    return ActiveMention(start: atIndex, end: endIndex, query: String(querySub))
  }

  public static func candidates(
    query: String,
    members: [ConversationMemberItem],
    currentUserId: String?
  ) -> [MentionTarget] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let allLabel = tr("group.mentionAll")
    var out: [MentionTarget] = []
    if q.isEmpty || allLabel.lowercased().contains(q) || "all".contains(q) || "所有人".contains(q) {
      out.append(MentionTarget(id: "all", displayName: allLabel, isAll: true))
    }
    for member in members {
      if let currentUserId, member.principal_id == currentUserId { continue }
      let name = (member.display_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !name.isEmpty else { continue }
      if q.isEmpty || name.lowercased().contains(q) {
        out.append(
          MentionTarget(
            id: member.principal_id,
            displayName: name,
            avatarURL: member.avatar_url,
            principalType: member.principal_type
          ))
      }
    }
    return out
  }

  public static func insert(
    _ target: MentionTarget,
    into text: String,
    replacing mention: ActiveMention
  ) -> (text: String, cursorUTF16: Int) {
    let inserted = "@\(target.displayName) "
    let prefix = text[..<mention.start]
    let suffix = text[mention.end...]
    let nextText = String(prefix) + inserted + String(suffix)
    let cursorUTF16 = prefix.utf16.count + inserted.utf16.count
    return (nextText, cursorUTF16)
  }

  private static func isWordScalar(_ ch: Character?) -> Bool {
    guard let ch else { return false }
    if ch == "_" { return true }
    return ch.isLetter || ch.isNumber
  }

  public static func resolveMentionIDs(
    in content: String,
    members: [ConversationMemberItem],
    currentUserId: String?
  ) -> [String] {
    let allLabel = tr("group.mentionAll").lowercased()
    var ids: [String] = []
    var seen = Set<String>()

    let lower = content.lowercased()
    var idx = content.startIndex
    while idx < content.endIndex {
      if content[idx] == "@",
        idx == content.startIndex || content[content.index(before: idx)].isWhitespace
      {
        let afterAt = content.index(after: idx)
        let restLower = lower[afterAt...]
        let allMatched = ([allLabel] + allTokens).contains { tok in
          guard !tok.isEmpty, restLower.hasPrefix(tok) else { return false }
          let end = restLower.index(restLower.startIndex, offsetBy: tok.count)
          let nextChar: Character? = end < restLower.endIndex ? restLower[end] : nil
          return !isWordScalar(nextChar)
        }
        if allMatched, seen.insert("all").inserted {
          ids.append("all")
        }
        for member in members {
          if let currentUserId, member.principal_id == currentUserId { continue }
          let name = (member.display_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
          guard !name.isEmpty, restLower.hasPrefix(name) else { continue }
          let end = restLower.index(restLower.startIndex, offsetBy: name.count)
          let nextChar: Character? = end < restLower.endIndex ? restLower[end] : nil
          if !isWordScalar(nextChar), seen.insert(member.principal_id).inserted {
            ids.append(member.principal_id)
          }
        }
      }
      idx = content.index(after: idx)
    }
    return ids
  }

  public static func mentionRanges(
    in content: String,
    members: [ConversationMemberItem]
  ) -> [Range<String.Index>] {
    var names = Set<String>([tr("group.mentionAll")] + allTokens)
    for m in members {
      let n = (m.display_name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if !n.isEmpty { names.insert(n) }
    }
    let sorted = names.sorted { $0.count > $1.count }
    guard !sorted.isEmpty else { return [] }

    var ranges: [Range<String.Index>] = []
    var idx = content.startIndex
    while idx < content.endIndex {
      if content[idx] == "@",
        idx == content.startIndex || content[content.index(before: idx)].isWhitespace
      {
        let afterAt = content.index(after: idx)
        var matchedEnd: String.Index?
        for name in sorted {
          guard
            let end = content.index(afterAt, offsetBy: name.count, limitedBy: content.endIndex),
            content[afterAt..<end].compare(name, options: .caseInsensitive) == .orderedSame
          else { continue }
          let nextChar: Character? = end < content.endIndex ? content[end] : nil
          if !isWordScalar(nextChar) {
            matchedEnd = end
            break
          }
        }
        if let end = matchedEnd {
          ranges.append(idx..<end)
          idx = end
          continue
        }
      }
      idx = content.index(after: idx)
    }
    return ranges
  }
}
