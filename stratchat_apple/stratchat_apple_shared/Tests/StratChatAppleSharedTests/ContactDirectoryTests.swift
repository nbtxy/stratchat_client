import Testing
@testable import StratChatAppleShared

private let directory = ContactDirectory(["张三", "123", "Alice", "小林", "Éric", "Anna"].map {
  UserProfile(user_id: $0, email: $0 == "小林" ? "lin@example.com" : nil, display_name: $0, avatar_url: nil)
})

@Test func contactsSortByPhoneticName() {
  let sections = directory.sections(matching: "")
  #expect(sections.map(\.title) == ["A", "E", "X", "Z", "#"])
  #expect(sections.first?.users.map(\.label) == ["Alice", "Anna"])
  #expect(ContactDirectory([]).sections(matching: "").isEmpty)
}

@Test func searchContactNamesAndEmail() {
  for query in ["小林", " xiaoLin ", "xL", "LIN@example.com"] {
    #expect(directory.sections(matching: query).flatMap(\.users).map(\.label) == ["小林"])
  }
  #expect(directory.sections(matching: "xyz").isEmpty)
}
