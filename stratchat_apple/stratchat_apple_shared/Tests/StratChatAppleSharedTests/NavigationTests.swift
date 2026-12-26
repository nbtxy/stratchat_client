import Testing
@testable import StratChatAppleShared

@Test func switchingTabsKeepsSelection() {
  var state = WorkspaceNavigation()
  state.apply(.chat("a"))
  state.apply(.tab(.contacts))
  #expect(state.visibleChatID == nil)
  #expect(state.selectedChatID == "a")
  state.apply(.tab(.chats))
  #expect(state.visibleChatID == "a")
}

@Test func crossTabNavigationAndBack() {
  var state = WorkspaceNavigation()
  state.apply(.tab(.contacts))
  state.apply(.chat("a"))
  state.apply(.chat("b"))
  #expect(state.tab == .contacts)
  #expect(state.visibleChatID == "b")
  state.apply(.closeChat)
  #expect(state.tab == .contacts)
  #expect(state.visibleChatID == nil)
}

@Test func logoutResetsSelection() {
  var state = WorkspaceNavigation()
  state.apply(.chat("a"))
  state.apply(.tab(.contacts))
  state.apply(.reset)
  #expect(state == WorkspaceNavigation())
}

@MainActor @Test func profileValidationUsesUTF16Length() {
  #expect(!ProfileViewModel.valid("  "))
  #expect(ProfileViewModel.valid(String(repeating: "🙂", count: 32)))
  #expect(!ProfileViewModel.valid(String(repeating: "🙂", count: 33)))
}
