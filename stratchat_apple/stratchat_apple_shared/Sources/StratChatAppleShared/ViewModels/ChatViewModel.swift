import Foundation

@MainActor public struct ChatViewModel {
  private let store: StratChatStore
  private let id: String
  public init(_ store: StratChatStore, id: String) {
    self.store = store
    self.id = id
  }
  public var conversation: ConversationItem? {
    store.snapshot.conversations.first { $0.id == id }
  }
  public var messages: [ChatMessageItem]? {
    if store.snapshot.active_conversation_id == id { return store.snapshot.active_messages }
    guard let local = store.localMessages, local.first?.conversation_id == id else { return nil }
    return local
  }
  public var draft: String {
    get { store.drafts[id] ?? "" }
    nonmutating set { store.drafts[id] = newValue }
  }
  public func loadOlder() { store.dispatch(["type": "older_messages"]) }
  public func send(_ text: String, replyingTo reply: ChatMessageItem?) {
    let content = text.trimmed
    guard !content.isEmpty else { return }
    var metaObj: [String: Any] = [:]
    if let reply {
      metaObj["reply_to"] = reply.message_id
      metaObj["quote"] = reply.quoteSummary
    }
    if let conv = conversation, conv.type == "group" {
      let mentions = MentionHelper.resolveMentionIDs(
        in: content,
        members: conv.members ?? [],
        currentUserId: store.snapshot.user?.user_id
      )
      if !mentions.isEmpty {
        metaObj["mentions"] = mentions
      }
    }
    var metadata: String?
    if !metaObj.isEmpty,
      let data = try? JSONSerialization.data(withJSONObject: metaObj)
    {
      metadata = String(decoding: data, as: UTF8.self)
    }
    store.sendMessage(content, conversationId: id, metadata: metadata)
    draft = ""
  }
  public func retry(_ item: ChatMessageItem) {
    store.sendMessage(
      item.content, conversationId: id, retryID: item.client_msg_id,
      metadata: item.metadata_json, messageType: item.type)
  }
  public func deleteFailed(_ item: ChatMessageItem) {
    store.dispatch(["type": "delete_failed_message", "client_msg_id": item.client_msg_id])
  }
}
