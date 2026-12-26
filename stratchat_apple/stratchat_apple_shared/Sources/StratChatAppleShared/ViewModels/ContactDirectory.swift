import Foundation

/// Build the phonetic index once per friends snapshot, not on every keystroke.
public struct ContactDirectory: Sendable {
  public struct Section: Sendable {
    public let title: String
    public let users: [UserProfile]
  }

  private struct Entry: Sendable {
    let user: UserProfile
    let section: String
    let spelling: String
    let initials: String

    init(_ user: UserProfile) {
      self.user = user
      let name = user.label.trimmed
      let latin = name.applyingTransform(.mandarinToLatin, reverse: false) ?? name
      let words = latin.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        .uppercased().split(whereSeparator: \.isWhitespace)
      spelling = words.joined()
      initials = String(words.compactMap(\.first))
      if let first = spelling.first, first.isASCII && first.isLetter {
        section = String(first)
      } else {
        section = "#"
      }
    }
  }

  private let entries: [Entry]
  private let allSections: [Section]

  public init(_ users: [UserProfile]) {
    let groups = Dictionary(grouping: users.map(Entry.init), by: \.section)
    let titles = groups.keys.filter { $0 != "#" }.sorted() + (groups["#"] == nil ? [] : ["#"])
    let sorted = titles.map { title in
      groups[title, default: []].sorted { a, b in
        if a.spelling == b.spelling { return a.user.user_id < b.user.user_id }
        return a.spelling.localizedStandardCompare(b.spelling) == .orderedAscending
      }
    }
    entries = sorted.flatMap { $0 }
    allSections = zip(titles, sorted).map { Section(title: $0, users: $1.map(\.user)) }
  }

  public func sections(matching text: String) -> [Section] {
    let query = text.trimmed
    guard !query.isEmpty else { return allSections }
    let key = query.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
      .uppercased().filter { !$0.isWhitespace }
    let matches = entries.filter { entry in
      entry.user.label.localizedCaseInsensitiveContains(query)
        || entry.user.email?.localizedCaseInsensitiveContains(query) == true
        || entry.spelling.contains(key) || entry.initials.contains(key)
    }
    return matches.isEmpty ? [] : [Section(title: tr("ui.contacts"), users: matches.map(\.user))]
  }
}
