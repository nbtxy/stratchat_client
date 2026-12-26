import Foundation
import KeychainAccess
import Observation

/// Observable MainActor store that owns `StratChatEngineBridge` and exposes clean UI state/actions.
@Observable
@MainActor
public final class StratChatStore {
    public private(set) var snapshot = AppSnapshot() {
        didSet {
            if snapshot.user?.user_id != oldValue.user?.user_id || snapshot.authenticated != oldValue.authenticated {
                resetSessionCaches()
                if snapshot.authenticated, let id = snapshot.user?.user_id {
                    pages = ConversationPages()
                    mediaCache = MediaCache(server: apiBaseURL, user: id)
                }
            }
            pages?.receive(snapshot.active_messages, in: snapshot.active_conversation_id)
        }
    }
    private var pages: ConversationPages?
    public var localMessages: [ChatMessageItem]? { pages?.preview }

    @ObservationIgnored private(set) var mediaCache: MediaCache?
    @ObservationIgnored private var tickets: [String: CheckedContinuation<URL, Error>] = [:]

    private func resetSessionCaches() {
        pages?.clear()
        pages = nil
        if let old = mediaCache {
            mediaCache = nil
            Task { await old.clear() }
        }
        for ticket in tickets.values { ticket.resume(throwing: CancellationError()) }
        tickets.removeAll()
    }

    func downloadURL(key: String, cache: MediaCache) async throws -> URL {
        guard mediaCache === cache else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { continuation in
            let id = UUID().uuidString
            tickets[id] = continuation
            request(["type": "media_download", "file": ["key": key]], silent: true) { [weak self] data in
                guard let ticket = self?.tickets.removeValue(forKey: id) else { return }
                if let raw = data?["url"] as? String, let url = URL(string: raw) {
                    ticket.resume(returning: url)
                } else {
                    ticket.resume(throwing: URLError(.badServerResponse))
                }
            }
        }
    }
    public private(set) var lastError: String?
    public private(set) var devOtpHint: String?
    public private(set) var isBusy: Bool = false
    public var apiBaseURL: String {
        didSet { if apiBaseURL != oldValue { resetSessionCaches() } }
    }
    public let defaultApiBaseURL: String
    public var isDefaultServerURL: Bool {
        UserDefaults.standard.string(forKey: serverURLKey) == nil
    }

    public var language = AppLanguage.selected {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: AppLanguage.preferenceKey)
            updateLanguage()
        }
    }
    public private(set) var effectiveLanguage = AppLanguage.selected.resolved

    private func updateLanguage() {
        let next = language.resolved
        guard next != effectiveLanguage else { return }
        effectiveLanguage = next
        if let (token, env) = pendingToken { registerAPNs(token: token, env: env) }
    }

    public private(set) var navigation = WorkspaceNavigation()
    public var removalCandidate: ConversationItem?
    public var drafts: [String: String] = [:]
    public var notice: String?
    public var friendQuery = ""
    private var pendingRoute: [String: String]?
    private var pendingGroupCode: String?
    private var pendingToken: (String, String)?
    private var unhidingChats: Set<String> = []
    private var responses: [String: (silent: Bool, failure: (([String: Any]?) -> Void)?, complete: ([String: Any]?) -> Void)] = [:]
    private var bridge: StratChatEngineBridge?
    private let keychain = Keychain(service: "app.stratchat.session")
    private var refreshTokenKey: String { "im_refresh_token@" + apiBaseURL }
    private let serverURLKey = "stratchat_api_base_url"

    public init(apiBaseURL: String, platform: String, deviceName: String) {
        self.defaultApiBaseURL = apiBaseURL
        let savedURL = UserDefaults.standard.string(forKey: "stratchat_api_base_url")
        let effectiveURL = (savedURL?.isEmpty == false) ? savedURL! : apiBaseURL
        self.apiBaseURL = effectiveURL

        let appSupport =
            FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dataDir = appSupport.appendingPathComponent("StratChat", isDirectory: true).path

        let savedRefresh = try? keychain.get("im_refresh_token@" + effectiveURL)
        let cfg: [String: Any] = [
            "external_token_storage": true,
            "saved_refresh_token": savedRefresh ?? "",
            "data_dir": dataDir,
            "api_base_url": effectiveURL,
            "platform": platform,
            "device_name": deviceName,
        ]
        let cfgJSON = Self.encodeJSON(cfg)

        self.bridge = StratChatEngineBridge(configJSON: cfgJSON) { [weak self] eventJSON in
            // Preserve the serial engine’s event order, including pending → sent/failed.
            DispatchQueue.main.async { [weak self] in
                self?.handleCoreEvent(eventJSON)
            }
        }

        if let initial = bridge?.snapshotJSON() {
            applySnapshotJSON(initial)
        }

        bridge?.start()
    }

    public func setForeground(_ foreground: Bool) {
        if foreground { updateLanguage() }
        bridge?.setForeground(foreground)
    }

    public func notifyNetworkChanged() {
        bridge?.notifyNetworkChanged()
    }

    public func updateServerURL(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        apiBaseURL = trimmed
        UserDefaults.standard.set(trimmed, forKey: serverURLKey)
        dispatch(["type": "set_api_base_url", "api_base_url": trimmed])
    }

    /// Switches server origin and clears the current session so tokens never cross environments.
    public func switchServerURL(_ urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if snapshot.authenticated {
            logout()
        } else {
            try? keychain.remove(refreshTokenKey)
        }
        lastError = nil
        devOtpHint = nil
        apiBaseURL = trimmed
        if trimmed == defaultApiBaseURL {
            UserDefaults.standard.removeObject(forKey: serverURLKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: serverURLKey)
        }
        dispatch(["type": "set_api_base_url", "api_base_url": trimmed])
    }

    public func resetServerURL() {
        switchServerURL(defaultApiBaseURL)
    }

    public private(set) var sendingOTP = false
    public private(set) var otpCooldown = OTPCooldown()
    private var otpTimer: Task<Void, Never>?

    private func startCooldown(_ email: String, seconds: Int) {
        otpCooldown.start(email, seconds: seconds)
        otpTimer?.cancel()
        otpTimer = Task { [weak self] in
            while self?.otpCooldown.active == true {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                self?.otpCooldown.refresh()
            }
        }
    }

    public func sendOTP(email: String, sent: @escaping () -> Void = {}) {
        guard !sendingOTP, !isBusy, otpCooldown.remaining(email) == 0 else { return }
        lastError = nil
        devOtpHint = nil
        sendingOTP = true
        isBusy = true
        request(["type": "auth_send_otp", "email": email.trimmed, "language": effectiveLanguage.rawValue],
                onFailure: { [weak self] response in
            if let seconds = response?["retry_after"] as? Int, seconds > 0 {
                self?.startCooldown(email, seconds: seconds)
            }
        }) { [weak self] data in
            self?.sendingOTP = false
            guard let data else { return }
            self?.startCooldown(email, seconds: data["cooldown_seconds"] as? Int ?? 60)
            sent()
        }
    }

    public func verifyOTP(email: String, code: String) {
        lastError = nil
        isBusy = true
        dispatch(["type": "auth_verify_otp", "email": email.trimmed, "code": code])
    }

    public func avatarURL(_ path: String?) -> URL? {
        guard let path, path.hasPrefix("/api/v1/media/avatars/") else { return nil }
        return URL(string: path, relativeTo: URL(string: apiBaseURL))?.absoluteURL
    }

    public func updateProfile(displayName: String, avatar: ProfileAvatar = .unchanged,
                              completion: @escaping (Bool) -> Void = { _ in }) {
        let name = displayName.trimmed
        guard !name.isEmpty, name.utf16.count <= 64 else {
            lastError = tr("ui.enterANicknameOfUpTo")
            completion(false)
            return
        }
        lastError = nil
        var command: [String: Any] = ["type": "auth_update_profile", "display_name": name]
        switch avatar {
        case .unchanged: break
        case .remove: command["avatar_url"] = NSNull()
        case .replace(let data):
            command["avatar_url"] = "data:image/jpeg;base64," + data.base64EncodedString()
        }
        request(command) { result in completion(result?["user"] != nil) }
    }

    public func logout() {
        resetSessionCaches()
        try? keychain.remove(refreshTokenKey)
        dispatch(["type": "auth_logout"])
    }

    public func registerAPNs(token: String, env: String = "production") {
        pendingToken = (token, env)
        guard snapshot.authenticated else { return }
        dispatch(["type": "register_apns", "apns_token": token, "apns_env": env, "language": effectiveLanguage.rawValue])
    }

    public func refreshAll() {
        dispatch(["type": "sync_friends"])
        dispatch(["type": "sync_conversations"])
    }

    public func sendFriendRequest(email: String, note: String = "") {
        dispatch(["type": "send_friend_request", "email": email, "note": note])
    }

    public func acceptFriendRequest(friendshipId: String) {
        dispatch(["type": "accept_friend_request", "friendship_id": friendshipId])
    }

    public func openDM(peerUserId: String) {
        if let existing = snapshot.conversations.first(where: { chat in
            chat.type == "dm_human"
                && (chat.members ?? []).contains(where: { $0.principal_id == peerUserId })
        }) {
            navigate(.chat(existing.id))
            return
        }
        startChat(["type": "open_dm", "peer_user_id": peerUserId])
    }

    public func createGroup(title: String, memberUserIds: [String]) {
        startChat(["type": "create_group", "title": title, "member_user_ids": memberUserIds])
    }

    public func groupInviteURL(conversationId: String, completion: @escaping (URL?) -> Void) {
        request(["type": "group_invite", "conversation_id": conversationId]) { [weak self] data in
            guard let self, let code = data?["code"] as? String, !code.isEmpty,
                  let encoded = code.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
            else {
                completion(nil)
                return
            }
            completion(URL(string: apiBaseURL + "/u/group#code=" + encoded))
        }
    }

    public func joinGroup(code: String) {
        let trimmed = code.trimmed
        guard !trimmed.isEmpty else { return }
        guard snapshot.authenticated, snapshot.user?.display_name != nil else {
            pendingGroupCode = trimmed
            return
        }
        startChat(["type": "join_group", "code": trimmed])
    }

    public func openConversation(_ conversationId: String) {
        if let bridge, let pages, let user = snapshot.user?.user_id {
            let latest = snapshot.conversations.first { $0.id == conversationId }?.latest_seq
            pages.select(conversationId, latest: latest) { [apiBaseURL] in
                bridge.cachedMessages(origin: apiBaseURL, user: user, conversation: conversationId)
            }
        }
        dispatch(["type": "open_conversation", "conversation_id": conversationId])
    }

    public func sendMessage(
        _ content: String, conversationId: String? = nil, retryID: String? = nil, metadata: String? = nil,
        messageType: String = "text"
    ) {
        var cmd: [String: Any] = ["type": "send_message", "content": content, "msg_type": messageType]
        if let conversationId { cmd["conversation_id"] = conversationId }
        if let retryID { cmd["client_msg_id"] = retryID }
        if let metadata { cmd["metadata_json"] = metadata }
        dispatch(cmd)
    }

    public func removeFromInbox(_ chat: ConversationItem) {
        dispatch([
            "type": "set_conversation_visibility", "conversation_id": chat.id,
            "hidden": true, "through_seq": chat.latest_seq ?? 0,
        ])
    }

    public func navigate(_ route: WorkspaceRoute) {
        guard case .chat(let id) = route else {
            navigation.apply(route)
            return
        }
        if snapshot.conversations.contains(where: { $0.id == id && $0.is_hidden == true }) {
            unhidingChats.insert(id)
            presentChat(id)
            request(["type": "set_conversation_visibility", "conversation_id": id, "hidden": false]) {
                [weak self] result in
                guard let self else { return }
                unhidingChats.remove(id)
                if result == nil, navigation.visibleChatID == id,
                   snapshot.conversations.contains(where: { $0.id == id && $0.is_hidden == true })
                {
                    navigate(.closeChat)
                }
            }
        } else {
            presentChat(id)
        }
    }

    private func presentChat(_ id: String) {
        navigation.apply(.chat(id))
        if !snapshot.conversations.contains(where: { $0.id == id }) {
            dispatch(["type": "sync_conversations"])
        }
    }

    func startChat(_ command: [String: Any], draft: String? = nil) {
        request(command) { [weak self] data in
            guard let id = data?["conversation_id"] as? String else { return }
            if let draft { self?.drafts[id] = draft }
            self?.navigate(.chat(id))
        }
    }

    public func handleNotification(_ info: [String: String]) {
        guard snapshot.authenticated, snapshot.user?.display_name != nil else {
            pendingRoute = info
            return
        }
        if let cid = info["conversation_id"] {
            navigate(.chat(cid))
        } else if info["friendship_id"] != nil {
            navigate(.tab(.contacts))
            dispatch(["type": "sync_friends"])
        }
    }

    public var friendInviteURL: URL? {
        guard let email = snapshot.user?.email,
              let encoded = email.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { return nil }
        return URL(string: apiBaseURL + "/u/invite#email=" + encoded)
    }

    public func handleUniversalLink(_ url: URL) {
        var parts = url.pathComponents.filter { $0 != "/" }
        if url.scheme == "stratchat", let host = url.host {
            parts.insert(host, at: 0)
        } else if !["https", "http"].contains(url.scheme)
            || !["stratchat.app", URL(string: apiBaseURL)?.host].contains(url.host)
        {
            lastError = tr("ui.useAStratchatInviteLink")
            return
        }
        if parts.first == "web" { parts.removeFirst() }
        if parts == ["u", "invite"],
           let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment,
           fragment.hasPrefix("email="),
           fragment.contains("@")
        {
            friendQuery = String(fragment.dropFirst("email=".count))
            navigate(.tab(.contacts))
            return
        }
        if parts == ["u", "group"],
           let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment,
           fragment.hasPrefix("code=")
        {
            let raw = String(fragment.dropFirst("code=".count))
            let code = raw.removingPercentEncoding ?? raw
            guard !code.isEmpty else {
                lastError = tr("ui.invalidInviteLink")
                return
            }
            joinGroup(code: code)
            return
        }
        lastError = tr("ui.invalidInviteLink")
    }

    public func request(_ cmd: [String: Any], silent: Bool = false, onFailure: (([String: Any]?) -> Void)? = nil, completion: @escaping ([String: Any]?) -> Void) {
        var command = cmd
        let id = UUID().uuidString
        command["id"] = id
        responses[id] = (silent, onFailure, completion)
        dispatch(command)
    }

    public func fetch<T: Decodable>(_ cmd: [String: Any], _ field: String? = nil, completion: @escaping (T) -> Void) {
        request(cmd) { [weak self] response in
            guard let response else { return }
            let object: Any = field.flatMap { response[$0] } ?? response
            do {
                let data = try JSONSerialization.data(withJSONObject: object)
                completion(try JSONDecoder().decode(T.self, from: data))
            } catch {
                self?.lastError = tr("ui.couldNotReadTheServerResponse")
            }
        }
    }

    public func clearError() {
        lastError = nil
        notice = nil
    }

    public func dispatch(_ dict: [String: Any]) {
        var copy = dict
        if copy["id"] == nil {
            copy["id"] = UUID().uuidString
        }
        bridge?.dispatch(Self.encodeJSON(copy))
    }

    private func handleCoreEvent(_ json: String) {
        guard let data = json.data(using: .utf8),
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = obj["type"] as? String
        else { return }

        if type == "snapshot", let payload = obj["payload"],
            let pData = try? JSONSerialization.data(withJSONObject: payload),
            let decoded = try? JSONDecoder().decode(AppSnapshot.self, from: pData)
        {
            let previous = snapshot
            self.snapshot = decoded
            // A removal on another device (or being removed from a group) closes the selected thread.
            for chat in decoded.conversations where chat.is_hidden != true {
                unhidingChats.remove(chat.id)
            }
            if let id = navigation.visibleChatID, !unhidingChats.contains(id) {
                let hidden = decoded.conversations.contains(where: { $0.id == id && $0.is_hidden == true })
                let removed = previous.conversations.contains(where: { $0.id == id })
                    && !decoded.conversations.contains(where: { $0.id == id })
                if hidden || removed {
                    navigate(.closeChat)
                }
            }
            if decoded.authenticated && !previous.authenticated {
                if let (token, env) = pendingToken { registerAPNs(token: token, env: env) }
            }
            if decoded.authenticated, decoded.user?.display_name != nil, let route = pendingRoute {
                pendingRoute = nil
                handleNotification(route)
            }
            if decoded.authenticated, decoded.user?.display_name != nil, let code = pendingGroupCode {
                pendingGroupCode = nil
                joinGroup(code: code)
            }
            return
        }

        if type == "session_cleared" {
            resetSessionCaches()
            let origin = (obj["payload"] as? [String: Any])?["origin"] as? String ?? apiBaseURL
            try? keychain.remove("im_refresh_token@" + origin)
            try? keychain.remove("refresh_token")
            isBusy = false
            navigate(.reset)
            removalCandidate = nil
            drafts = [:]
            responses = [:]
            pendingRoute = nil
            pendingGroupCode = nil
            unhidingChats.removeAll()
            devOtpHint = nil
            friendQuery = ""
            clearError()
            return
        }
        if type == "sync_error" {
            lastError = localizedFailure((obj["payload"] as? [String: Any])?["message"] as? String)
        }
        if type == "session_tokens_updated",
            let payload = obj["payload"] as? [String: Any],
            let rt = payload["refresh_token"] as? String, !rt.isEmpty
        {
            guard let origin = payload["origin"] as? String, origin == apiBaseURL else { return }
            do {
                try keychain.accessibility(.afterFirstUnlockThisDeviceOnly).set(rt, key: refreshTokenKey)
                try? keychain.remove("refresh_token")
            } catch {
                notice = tr("ui.couldNotSaveToKeychainYou")
            }
            return
        }

        if type == "command_result", let payload = obj["payload"] as? [String: Any] {
            let ok = payload["ok"] as? Bool ?? false
            let response = payload["data"] as? [String: Any]
            let completion = responses.removeValue(forKey: payload["id"] as? String ?? "")
            defer {
                if !ok { completion?.failure?(response) }
                completion?.complete(ok ? response : nil)
            }
            if completion?.silent == true { return }
            isBusy = false
            if !ok {
                lastError = localizedFailure(payload["error"] as? String)
            } else if let dataObj = payload["data"] as? [String: Any] {
                if let devCode = dataObj["dev_code"] as? String {
                    devOtpHint = devCode
                }
            }
            return
        }

        // CoreEngine already emits a fresh "snapshot" event on message_received/ack,
        // so we avoid re-entrantly pulling snapshotJSON from the main thread.
    }

    private func applySnapshotJSON(_ raw: String) {
        guard let data = raw.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(AppSnapshot.self, from: data)
        else { return }
        self.snapshot = decoded
    }

    private static func encodeJSON(_ obj: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
            let s = String(data: data, encoding: .utf8)
        else { return "{}" }
        return s
    }
}
