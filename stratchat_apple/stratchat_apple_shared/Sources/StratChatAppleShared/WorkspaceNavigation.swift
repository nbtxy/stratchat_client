public enum RootRoute { case login, profile, workspace }

public enum WorkspaceRoute: Hashable {
  case tab(WorkspaceTab)
  case chat(String)
  case closeChat
  case reset
}

/// Each tab keeps its selection when another tab becomes visible.
public struct WorkspaceNavigation: Equatable {
  public private(set) var tab: WorkspaceTab = .chats
  private var selections: [WorkspaceTab: String] = [:]
  public var selectedChatID: String? { selections[tab] ?? selections[.chats] }
  public var visibleChatID: String? { selections[tab] }

  mutating func apply(_ route: WorkspaceRoute) {
    switch route {
    case .tab(let tab): self.tab = tab
    case .chat(let id): selections[tab] = id
    case .closeChat: selections.removeValue(forKey: tab)
    case .reset: self = Self()
    }
  }
}
