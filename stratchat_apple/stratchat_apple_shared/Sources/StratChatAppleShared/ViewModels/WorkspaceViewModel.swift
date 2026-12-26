import Foundation

@MainActor public struct WorkspaceViewModel {
  private let store: StratChatStore
  public init(_ store: StratChatStore) { self.store = store }

  public var root: RootRoute {
    guard store.snapshot.authenticated else { return .login }
    return store.snapshot.user?.display_name == nil ? .profile : .workspace
  }

  public var unread: Int {
    store.snapshot.conversations.reduce(0) {
      $0 + ($1.is_hidden == true ? 0 : $1.unread_count ?? 0)
    }
  }
  public var pending: Int { store.snapshot.friends.incoming.count }
  public var visibleChat: String? { store.navigation.visibleChatID }
}

@MainActor public struct InboxViewModel {
  public let chats: [ConversationItem]
  public let matches: [UserProfile]

  public init(_ store: StratChatStore, query: String, includeHidden: Bool = false) {
    let snapshot = store.snapshot
    let me = snapshot.user?.user_id
    chats = snapshot.conversations.filter { chat in
      guard chat.is_hidden != true || (includeHidden && !query.isEmpty) else { return false }
      return query.isEmpty
        || chat.displayTitle(currentUserId: me).localizedCaseInsensitiveContains(query)
        || (chat.members ?? []).contains {
          $0.principal_id != me && ($0.display_name ?? "").localizedCaseInsensitiveContains(query)
        }
    }
    let peers = Set(
      chats.filter { $0.type == "dm_human" }.flatMap { ($0.members ?? []).map(\.principal_id) })
    matches =
      query.isEmpty
      ? []
      : snapshot.friends.friends.map(\.user).filter {
        (includeHidden || !peers.contains($0.user_id))
          && ($0.label + " " + ($0.email ?? "")).localizedCaseInsensitiveContains(query)
      }
  }
}
