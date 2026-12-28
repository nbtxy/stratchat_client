import Foundation
import Observation

@Observable @MainActor public final class AccountViewModel {
  private struct MeResponse: Decodable {
    let sessions: [LoginSession]?
    let feedback_group_enabled: Bool?
  }
  private let store: StratChatStore
  public private(set) var sessions: [LoginSession] = []
  public private(set) var feedbackGroupEnabled = false
  public private(set) var joiningFeedbackGroup = false
  public init(_ store: StratChatStore) { self.store = store }
  public func reload(updated: @escaping () -> Void = {}) {
    store.fetch(["type": "fetch_sessions"]) { [weak self] (me: MeResponse) in
      self?.sessions = me.sessions ?? []
      self?.feedbackGroupEnabled = me.feedback_group_enabled ?? false
      updated()
    }
  }
  public func joinFeedbackGroup(completed: @escaping (String?) -> Void = { _ in }) {
    guard !joiningFeedbackGroup else { return }
    joiningFeedbackGroup = true
    store.request(["type": "join_feedback_group"]) { [weak self] response in
      self?.joiningFeedbackGroup = false
      guard let cid = response?["conversation_id"] as? String, !cid.isEmpty else {
        return completed(nil)
      }
      self?.store.navigate(.chat(cid))
      completed(cid)
    }
  }
  public func revoke(_ session: LoginSession, updated: @escaping () -> Void = {}) {
    guard !session.is_current else { return }
    store.request(["type": "revoke_session", "session_id": session.id]) { [weak self] _ in
      self?.reload(updated: updated)
    }
  }
}

@MainActor public struct LoginViewModel {
  private let store: StratChatStore
  public init(_ store: StratChatStore) { self.store = store }
  public func sendCode(_ email: String, sent: @escaping () -> Void) {
    guard email.trimmed.contains("@") else {
      store.notice = tr("ui.enterYourEmailAddress")
      return
    }
    store.sendOTP(email: email.trimmed, sent: sent)
  }
  public func verify(email: String, code: String) {
    guard !email.trimmed.isEmpty, !code.trimmed.isEmpty else {
      store.notice = tr("ui.fillInAllFields")
      return
    }
    store.verifyOTP(email: email.trimmed, code: code.trimmed)
  }
}

@MainActor public struct ProfileViewModel {
  private let store: StratChatStore
  public init(_ store: StratChatStore) { self.store = store }
  public static func valid(_ name: String) -> Bool {
    !name.trimmed.isEmpty && name.trimmed.utf16.count <= 64
  }
  public func save(
    _ name: String, avatar: ProfileAvatar = .unchanged,
    completion: @escaping (Bool) -> Void = { _ in }
  ) {
    store.updateProfile(displayName: name.trimmed, avatar: avatar, completion: completion)
  }
}
