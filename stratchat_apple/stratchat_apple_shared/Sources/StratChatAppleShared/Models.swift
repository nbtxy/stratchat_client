import Foundation

public struct UserProfile: Codable, Sendable, Equatable {
    public let user_id: String
    public let email: String?
    public let display_name: String?
    public let avatar_url: String?

    public var label: String {
        if let dn = display_name, !dn.isEmpty { return dn }
        return email ?? tr("ui.user")
    }
}

public struct FriendRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: String { friendship_id }
    public let friendship_id: String
    public let status: String
    public let note: String?
    public let user: UserProfile
}

public struct FriendsSnapshot: Codable, Sendable, Equatable {
    public var friends: [FriendRecord] = []
    public var incoming: [FriendRecord] = []
    public var blocked: [FriendRecord]?
    public var outgoing: [FriendRecord] = []
}

public struct ConversationMemberItem: Codable, Sendable, Equatable {
    public let principal_id: String
    public let principal_type: String
    public let role: String
    public let avatar_url: String?
    public let display_name: String?
}

public struct ConversationItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String { conversation_id }
    public let conversation_id: String
    public let type: String
    public let title: String?
    public let updated_at: Int64
    public let is_hidden: Bool?
    public let last_preview: String?
    public let last_sender_id: String?
    public let unread_count: Int?
    public let latest_seq: Int64?
    public let last_read_seq: Int64?
    public let members: [ConversationMemberItem]?

    public func displayTitle(currentUserId: String?) -> String {
        if let title, !title.isEmpty { return title }
        if let peer = members?.first(where: { $0.principal_id != currentUserId }) {
            return peer.display_name ?? tr("ui.member")
        }
        return tr("ui.chat")
    }
}

public struct ChatMessageItem: Codable, Sendable, Identifiable, Equatable {
    public var id: String { client_msg_id.isEmpty ? message_id : client_msg_id }
    public let seq: Int64
    public let message_id: String
    public let client_msg_id: String
    public let conversation_id: String
    public let sender_id: String
    public let sender_type: String
    public let type: String
    public let content: String
    public let metadata_json: String?
    public let created_at: Int64
    public let delivery_state: String?
}

public struct AppSnapshot: Codable, Sendable, Equatable {
    public var authenticated: Bool = false
    public var user: UserProfile?
    public var device_id: String = ""
    public var platform: String = ""
    public var inbox_connected: Bool = false
    public var conversation_connected: Bool = false
    public var active_conversation_id: String = ""
    public var friends: FriendsSnapshot = FriendsSnapshot()
    public var conversations: [ConversationItem] = []
    public var active_messages: [ChatMessageItem] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        authenticated = try c.decodeIfPresent(Bool.self, forKey: .authenticated) ?? false
        user = try c.decodeIfPresent(UserProfile.self, forKey: .user)
        device_id = try c.decodeIfPresent(String.self, forKey: .device_id) ?? ""
        platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? ""
        inbox_connected = try c.decodeIfPresent(Bool.self, forKey: .inbox_connected) ?? false
        conversation_connected = try c.decodeIfPresent(Bool.self, forKey: .conversation_connected) ?? false
        active_conversation_id = try c.decodeIfPresent(String.self, forKey: .active_conversation_id) ?? ""
        friends = try c.decodeIfPresent(FriendsSnapshot.self, forKey: .friends) ?? FriendsSnapshot()
        conversations = try c.decodeIfPresent([ConversationItem].self, forKey: .conversations) ?? []
        active_messages = try c.decodeIfPresent([ChatMessageItem].self, forKey: .active_messages) ?? []
    }
}

public struct LoginSession: Decodable, Identifiable {
    public var id: String { session_id }
    public let session_id: String
    public let platform: String?
    public let device_name: String?
    public let is_current: Bool
    public let last_seen: Int64
}

public enum WorkspaceTab: Hashable { case chats, contacts, account }
