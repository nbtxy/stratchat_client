import Foundation
import Observation

@Observable @MainActor public final class ContactsViewModel {
  private let store: StratChatStore
  private var query = ""
  public private(set) var results: [UserProfile] = []
  public init(_ store: StratChatStore) { self.store = store }
  public var friends: FriendsSnapshot { store.snapshot.friends }
  private var indexedUsers: [UserProfile] = []
  private var directory = ContactDirectory([])
  public func sections(matching query: String) -> [ContactDirectory.Section] {
    let users = friends.friends.map(\.user)
    if indexedUsers != users {
      indexedUsers = users
      directory = ContactDirectory(users)
    }
    return directory.sections(matching: query)
  }
  public func clear() {
    query = ""
    results = []
  }
  public func search(_ text: String, updated: @escaping () -> Void = {}) {
    let value = text.trimmed
    guard value.contains("@") else {
      store.notice = tr("ui.enterYourFriendsFullEmailAddress")
      return
    }
    query = value
    store.fetch(["type": "search_friends", "query": value], "users") {
      [weak self] (users: [UserProfile]) in
      guard let self, query == value else { return }
      results = users
      if users.isEmpty { store.notice = tr("ui.userNotFound") }
      updated()
    }
  }
  public func invite(_ user: UserProfile, sent: @escaping () -> Void = {}) {
    store.request(["type": "send_friend_request", "target_user_id": user.user_id]) {
      [weak self] result in
      guard let self, result != nil else { return }
      clear()
      store.friendQuery = ""
      store.notice = tr("ui.friendRequestProcessed")
      sent()
    }
  }
  public func accept(_ id: String) { store.acceptFriendRequest(friendshipId: id) }
  public func reject(_ id: String) {
    store.dispatch(["type": "reject_friend_request", "friendship_id": id])
  }
  public func remove(_ id: String) { store.dispatch(["type": "remove_friend", "user_id": id]) }
  public func block(_ id: String) { store.dispatch(["type": "block_friend", "user_id": id]) }
  public func message(_ user: UserProfile) { store.openDM(peerUserId: user.user_id) }
}

@MainActor public struct GroupViewModel {
  private let store: StratChatStore
  private let chat: ConversationItem?
  public init(_ store: StratChatStore, chat: ConversationItem?) {
    self.store = store
    self.chat = chat
  }
  public var isOwner: Bool {
    guard let me = store.snapshot.user?.user_id else { return false }
    return chat?.members?.first(where: { $0.principal_id == me })?.role == "owner"
  }
  public var available: [UserProfile] {
    let existing = Set((chat?.members ?? []).map(\.principal_id))
    return store.snapshot.friends.friends.map(\.user).filter { !existing.contains($0.user_id) }
  }
  public var removableMembers: [ConversationMemberItem] {
    guard isOwner, let me = store.snapshot.user?.user_id else { return [] }
    return (chat?.members ?? []).filter { $0.principal_id != me }
  }
  public func removeMembers(_ ids: Set<String>, completed: @escaping (Bool) -> Void) {
    guard let chat, isOwner, !ids.isEmpty else { return completed(false) }
    store.request([
      "type": "remove_members",
      "conversation_id": chat.id,
      "member_user_ids": Array(ids),
    ]) { response in
      completed(response != nil)
    }
  }
  public func leave(completed: @escaping (Bool) -> Void) {
    guard let chat else { return completed(false) }
    store.request(["type": "leave_group", "conversation_id": chat.id]) { [weak store] response in
      let ok = response != nil
      if ok, store?.navigation.visibleChatID == chat.id {
        store?.navigate(.tab(.chats))
      }
      completed(ok)
    }
  }
  public func rename(_ title: String, completed: @escaping (Bool) -> Void) {
    guard let chat, isOwner else { return completed(false) }
    let trimmed = title.trimmed
    guard !trimmed.isEmpty, trimmed.count <= 80 else {
      store.notice = tr("ui.enterAGroupName")
      return completed(false)
    }
    store.request(["type": "rename_group", "conversation_id": chat.id, "title": trimmed]) { response in
      completed(response != nil)
    }
  }
  public func inviteURL(completed: @escaping (URL?) -> Void) {
    guard let chat else { return completed(nil) }
    store.groupInviteURL(conversationId: chat.id, completion: completed)
  }
  public func submit(title: String, ids: Set<String>, completed: @escaping (Bool) -> Void) {
    var command: [String: Any] = ["member_user_ids": Array(ids)]
    if let chat {
      guard !ids.isEmpty else {
        store.notice = tr("ui.selectAFriend")
        return completed(false)
      }
      command["type"] = "add_members"
      command["conversation_id"] = chat.id
    } else {
      guard !title.trimmed.isEmpty else {
        store.notice = tr("ui.enterAGroupName")
        return completed(false)
      }
      command["type"] = "create_group"
      command["title"] = title.trimmed
    }
    store.request(command) { [weak store] response in
      guard let response else { return completed(false) }
      if chat != nil { return completed(true) }
      guard let id = response["conversation_id"] as? String else { return completed(false) }
      completed(true)
      store?.navigate(.chat(id))
    }
  }
}
