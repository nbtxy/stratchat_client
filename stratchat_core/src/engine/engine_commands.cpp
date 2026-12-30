#include "engine/engine.hpp"

#include <sstream>

#include "engine/engine_internal.hpp"
#include "util/json_safe.hpp"

namespace stratchat {

void CoreEngine::handleCommand(const nlohmann::json& cmd) {
  const std::string req_id = jsonStr(cmd, "id");
  const std::string type = jsonStr(cmd, "type");
  const auto generation = session_generation_.load();

  if (type == "set_api_base_url") {
    const std::string next_url = jsonStr(cmd, "api_base_url");
    if (next_url.empty()) {
      emitCommandResult(req_id, false, {}, "api_base_url is required.");
      return;
    }
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      config_.api_base_url = next_url;
    }
    if (api_->baseUrl() != next_url) clearSession();
    api_->setBaseUrl(next_url);
    emitCommandResult(req_id, true, {{"api_base_url", next_url}});
    return;
  }

  if (type == "auth_send_otp") {
    const nlohmann::json body = {
        {"email", jsonStr(cmd, "email")},
        {"language", jsonStr(cmd, "language", "en")},
    };
    sync_executor_.post([this, req_id, body]() {
      auto res = api_->post("/api/v1/auth/email/send", body);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "auth_verify_otp") {
    nlohmann::json body = {{"email", jsonStr(cmd, "email")},
                           {"code", jsonStr(cmd, "code")},
                           {"device_id", config_.device_id},
                           {"platform", config_.platform}};
    if (!config_.device_name.empty()) {
      body["device_name"] = config_.device_name;
    }
    sync_executor_.post([this, req_id, generation, body]() {
      auto res = api_->post("/api/v1/auth/email/verify", body);
      if (!res.ok()) {
        executor_.post([this, req_id, res]() {
          emitCommandResult(req_id, false, res.body, extractHttpError(res));
        });
        return;
      }
      if (generation != session_generation_.load()) {
        executor_.post([this, req_id]() {
          emitCommandResult(req_id, false, {}, "session_changed");
        });
        return;
      }
      const auto user =
          res.body.contains("user") ? res.body["user"] : nlohmann::json(nullptr);
      {
        std::lock_guard<std::mutex> lk(state_mu_);
        current_user_ = user;
      }
      store_->setMeta("current_user", user.dump());
      persistTokens(generation,
                    jsonStr(res.body, "access_token"),
                    jsonStr(res.body, "refresh_token"),
                    jsonInt64(res.body, "expires_at", 0));
      executor_.post([this, req_id, generation, res]() {
        if (generation == session_generation_.load()) {
          if (started_) connectInboxWs();
          emitSnapshot();
        }
        emitCommandResult(req_id, true, res.body);
      });
      syncFriendsNetwork(generation);
      syncConversationsNetwork(generation, false);
    });
    return;
  }

  if (type == "auth_restore_refresh_token") {
    const std::string rt = jsonStr(cmd, "refresh_token");
    if (rt.empty()) {
      emitCommandResult(req_id, false, {}, "Failed to restore session.");
      return;
    }
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      refresh_token_ = rt;
    }
    if (!config_.external_token_storage) store_->setMeta("refresh_token", rt);
    sync_executor_.post([this, req_id, generation]() {
      if (!tryRefreshAccessToken(generation)) {
        executor_.post([this, req_id]() {
          emitCommandResult(req_id, false, {}, "Failed to restore session.");
        });
        return;
      }
      auto me = authedRequest(generation, "GET", "/api/v1/auth/me");
      if (generation != session_generation_.load()) {
        executor_.post([this, req_id]() {
          emitCommandResult(req_id, false, {}, "session_changed");
        });
        return;
      }
      if (me.ok() && me.body.contains("user")) {
        const auto user = me.body["user"];
        {
          std::lock_guard<std::mutex> lk(state_mu_);
          current_user_ = user;
        }
        store_->setMeta("current_user", user.dump());
      }
      executor_.post([this, req_id, generation]() {
        if (generation == session_generation_.load()) {
          if (started_) connectInboxWs();
          emitSnapshot();
        }
        emitCommandResult(req_id, true, {{"restored", true}});
      });
      syncFriendsNetwork(generation);
      syncConversationsNetwork(generation, false);
    });
    return;
  }

  if (type == "auth_update_profile") {
    nlohmann::json body = nlohmann::json::object();
    if (cmd.contains("display_name")) body["display_name"] = cmd["display_name"];
    if (cmd.contains("avatar_url")) body["avatar_url"] = cmd["avatar_url"];
    sync_executor_.post([this, req_id, generation, body]() {
      auto res = authedRequest(generation, "PATCH", "/api/v1/auth/profile", &body);
      if (generation == session_generation_.load() && res.ok() && res.body.contains("user")) {
        const auto user = res.body["user"];
        {
          std::lock_guard<std::mutex> lk(state_mu_);
          current_user_ = user;
        }
        store_->setMeta("current_user", user.dump());
      }
      executor_.post([this, req_id, generation, res]() {
        if (generation == session_generation_.load() && res.ok() && res.body.contains("user")) {
          emitSnapshot();
        }
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "auth_logout") {
    sync_executor_.post([this, req_id, generation]() {
      authedRequest(generation, "POST", "/api/v1/auth/logout");
      executor_.post([this, req_id, generation]() {
        if (generation == session_generation_.load()) clearSession();
        emitCommandResult(req_id, true, {{"logged_out", true}});
      });
    });
    return;
  }

  if (type == "register_apns") {
    nlohmann::json body = {
        {"apns_token", jsonStr(cmd, "apns_token")},
        {"apns_env", jsonStr(cmd, "apns_env", "production")},
        {"language", jsonStr(cmd, "language", "en")},
    };
    if (!config_.device_name.empty()) body["device_name"] = config_.device_name;
    sync_executor_.post([this, req_id, generation, body]() {
      auto res = authedRequest(generation, "PUT", "/api/v1/devices/apns", &body);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "older_messages") {
    const auto cid = active_conversation_id_;
    const auto current_limit = message_limit_;
    const auto conv_gen = conversation_generation_;
    const auto cached = store_->listMessages(cid, 0, current_limit + page_size_, true);
    const bool needs_network =
        !cid.empty() && !cached.empty() && cached.front().seq > 1 &&
        static_cast<int>(cached.size()) < current_limit + page_size_;
    if (!needs_network) {
      {
        std::lock_guard<std::mutex> lk(state_mu_);
        message_limit_ += page_size_;
      }
      emitSnapshot();
      emitCommandResult(req_id, true, {});
      return;
    }
    const auto before_seq = cached.front().seq;
    const auto cached_count = static_cast<int>(cached.size());
    sync_executor_.post([this, req_id, generation, conv_gen, cid, before_seq,
                         cached_count, current_limit]() {
      const bool loaded = loadPageNetwork(generation, cid, before_seq);
      executor_.post([this, req_id, generation, conv_gen, cid, loaded,
                      cached_count, current_limit]() {
        if (generation != session_generation_.load() ||
            conv_gen != conversation_generation_ ||
            cid != active_conversation_id_) {
          emitCommandResult(req_id, true, {});
          return;
        }
        if (!loaded && cached_count <= current_limit) {
          emitCommandResult(req_id, false, {}, "network_error");
          return;
        }
        {
          std::lock_guard<std::mutex> lk(state_mu_);
          message_limit_ += page_size_;
        }
        emitSnapshot();
        emitCommandResult(req_id, true, {});
      });
    });
    return;
  }

  if (type == "media_upload" || type == "media_download") {
    const auto body = jsonObj(cmd, "file");
    const std::string path =
        type == "media_upload" ? "/api/v1/media/upload" : "/api/v1/media/download";
    sync_executor_.post([this, req_id, generation, path, body]() {
      auto res = authedRequest(generation, "POST", path, &body);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "fetch_sessions" || type == "revoke_session") {
    const bool is_fetch = (type == "fetch_sessions");
    const std::string path =
        is_fetch ? "/api/v1/auth/me" : "/api/v1/auth/sessions/" + jsonStr(cmd, "session_id");
    sync_executor_.post([this, req_id, generation, is_fetch, path]() {
      auto res = authedRequest(generation, is_fetch ? "GET" : "DELETE", path);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "add_members") {
    const auto path = "/api/v1/conversations/" + jsonStr(cmd, "conversation_id") + "/members";
    nlohmann::json body = nlohmann::json::object();
    body["member_user_ids"] = jsonArr(cmd, "member_user_ids");
    sync_executor_.post([this, req_id, generation, path, body]() {
      auto res = authedRequest(generation, "POST", path, &body);
      if (res.ok()) syncConversationsNetwork(generation, false);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "remove_members") {
    const auto path =
        "/api/v1/conversations/" + jsonStr(cmd, "conversation_id") + "/members/remove";
    nlohmann::json body = nlohmann::json::object();
    body["member_user_ids"] = jsonArr(cmd, "member_user_ids");
    sync_executor_.post([this, req_id, generation, path, body]() {
      auto res = authedRequest(generation, "POST", path, &body);
      if (res.ok()) syncConversationsNetwork(generation, false);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "leave_group") {
    const auto cid = jsonStr(cmd, "conversation_id");
    const auto path = "/api/v1/conversations/" + cid + "/leave";
    sync_executor_.post([this, req_id, generation, cid, path]() {
      auto res = authedRequest(generation, "POST", path);
      if (res.ok()) {
        executor_.post([this, generation, cid]() {
          if (generation != session_generation_.load()) return;
          if (active_conversation_id_ == cid) {
            if (conv_ws_) conv_ws_->disconnect();
            ++conversation_generation_;
            std::lock_guard<std::mutex> lk(state_mu_);
            active_conversation_id_.clear();
            conversation_connected_ = false;
            synced_seq_ = 0;
            last_read_ = 0;
            pending_read_ = 0;
          }
        });
        syncConversationsNetwork(generation, false);
      }
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "rename_group") {
    const auto path = "/api/v1/conversations/" + jsonStr(cmd, "conversation_id");
    nlohmann::json body = {{"title", jsonStr(cmd, "title")}};
    sync_executor_.post([this, req_id, generation, path, body]() {
      auto res = authedRequest(generation, "PATCH", path, &body);
      if (res.ok()) syncConversationsNetwork(generation, false);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "group_invite") {
    const auto path = "/api/v1/conversations/" + jsonStr(cmd, "conversation_id") + "/invite";
    sync_executor_.post([this, req_id, generation, path]() {
      auto res = authedRequest(generation, "POST", path);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "join_group") {
    nlohmann::json body = {{"code", jsonStr(cmd, "code")}};
    sync_executor_.post([this, req_id, generation, body]() {
      auto res = authedRequest(generation, "POST", "/api/v1/conversations/groups/join", &body);
      if (res.ok()) syncConversationsNetwork(generation, false);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "join_feedback_group") {
    sync_executor_.post([this, req_id, generation]() {
      auto res = authedRequest(generation, "POST", "/api/v1/conversations/feedback/join");
      if (res.ok()) syncConversationsNetwork(generation, false);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "search_friends") {
    std::ostringstream encoded;
    for (unsigned char ch : jsonStr(cmd, "query")) {
      encoded << '%' << "0123456789ABCDEF"[ch >> 4] << "0123456789ABCDEF"[ch & 15];
    }
    const std::string path = "/api/v1/friends/search?q=" + encoded.str();
    sync_executor_.post([this, req_id, generation, path]() {
      auto res = authedRequest(generation, "GET", path);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "remove_friend" || type == "block_friend") {
    const bool is_remove = (type == "remove_friend");
    const auto path = "/api/v1/friends/" + jsonStr(cmd, "user_id") + (is_remove ? "" : "/block");
    sync_executor_.post([this, req_id, generation, is_remove, path]() {
      auto res = authedRequest(generation, is_remove ? "DELETE" : "POST", path);
      if (res.ok()) syncFriendsNetwork(generation);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "sync_friends") {
    sync_executor_.post([this, req_id, generation]() {
      syncFriendsNetwork(generation);
      executor_.post([this, req_id]() {
        emitCommandResult(req_id, true, store_->getFriendsJson());
      });
    });
    return;
  }

  if (type == "send_friend_request") {
    nlohmann::json body = nlohmann::json::object();
    if (cmd.contains("email")) body["email"] = cmd["email"];
    if (cmd.contains("target_user_id"))
      body["target_user_id"] = cmd["target_user_id"];
    if (cmd.contains("note")) body["note"] = cmd["note"];
    sync_executor_.post([this, req_id, generation, body]() {
      auto res = authedRequest(generation, "POST", "/api/v1/friends/requests", &body);
      if (res.ok()) syncFriendsNetwork(generation);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "accept_friend_request" || type == "reject_friend_request") {
    const std::string fid = jsonStr(cmd, "friendship_id");
    const std::string path = "/api/v1/friends/requests/" + fid +
                             (type == "accept_friend_request" ? "/accept" : "/reject");
    sync_executor_.post([this, req_id, generation, path]() {
      auto res = authedRequest(generation, "POST", path);
      if (res.ok()) syncFriendsNetwork(generation);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "sync_conversations") {
    sync_executor_.post([this, req_id, generation]() {
      syncConversationsNetwork(generation, false);
      executor_.post([this, req_id]() {
        emitCommandResult(req_id, true, store_->listConversationsJson());
      });
    });
    return;
  }

  if (type == "set_conversation_visibility") {
    const auto cid = jsonStr(cmd, "conversation_id");
    const bool hidden = cmd.at("hidden").get<bool>();
    nlohmann::json body = {{"hidden", hidden}};
    if (hidden) body["through_seq"] = jsonInt64(cmd, "through_seq", -1);
    sync_executor_.post([this, req_id, generation, cid, body]() {
      auto res = authedRequest(generation, "POST",
                               "/api/v1/conversations/" + cid + "/visibility", &body);
      if (res.ok() || res.status == 409) syncConversationsNetwork(generation, false);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "open_dm") {
    nlohmann::json body = {{"peer_user_id", jsonStr(cmd, "peer_user_id")}};
    sync_executor_.post([this, req_id, generation, body]() {
      auto res = authedRequest(generation, "POST", "/api/v1/conversations/dm", &body);
      const bool should_sync = res.ok() && jsonBool(res.body, "created", true);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
      if (should_sync) syncConversationsNetwork(generation, false);
    });
    return;
  }

  if (type == "create_group") {
    nlohmann::json body = {
        {"title", jsonStr(cmd, "title")},
        {"member_user_ids", jsonArr(cmd, "member_user_ids")},
    };
    sync_executor_.post([this, req_id, generation, body]() {
      auto res = authedRequest(generation, "POST", "/api/v1/conversations/groups", &body);
      if (res.ok()) syncConversationsNetwork(generation, false);
      executor_.post([this, req_id, res]() {
        emitCommandResult(req_id, res.ok(), res.body, extractHttpError(res));
      });
    });
    return;
  }

  if (type == "open_conversation") {
    const std::string cid = jsonStr(cmd, "conversation_id");
    ++conversation_generation_;
    const auto conv_gen = conversation_generation_;
    conv_ws_->disconnect();
    const auto cache = cid.empty() ? ChatCache{} : store_->chatCache(cid, page_size_);
    std::string access;
    std::string refresh;
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      pending_read_ = 0;
      last_read_ = cache.read;
      message_limit_ = page_size_;
      synced_seq_ = cache.cursor;
      conversation_connected_ = false;
      active_conversation_id_ = cid;
      access = access_token_;
      refresh = refresh_token_;
    }
    emitSnapshot();
    emitCommandResult(req_id, true, {{"conversation_id", cid}});
    if (!cid.empty() && !access.empty()) {
      connectConversationWs(cid);
      // The socket handshake also supplies an authoritative latest_seq if
      // the cached conversation summary was stale while the inbox was offline.
      if (cache.latest != synced_seq_) {
        if (cache.latest - synced_seq_ >= page_size_) synced_seq_ = 0;
        scheduleSyncConversationMessages(cid, conv_gen, synced_seq_);
      } else {
        markRead(cid, synced_seq_);
      }
    }
    return;
  }

  if (type == "delete_failed_message") {
    const std::string client_msg_id = jsonStr(cmd, "client_msg_id");
    if (client_msg_id.empty()) {
      emitCommandResult(req_id, false, {}, "client_msg_id is required.");
      return;
    }
    const bool deleted = store_->deleteLocalFailedMessage(client_msg_id);
    if (deleted) emitSnapshot();
    emitCommandResult(req_id, true, {{"deleted", deleted}});
    return;
  }

  if (type == "send_message") {
    const std::string cid = jsonStr(cmd, "conversation_id", active_conversation_id_);
    const std::string content = jsonStr(cmd, "content");
    const std::string client_msg_id =
        jsonStr(cmd, "client_msg_id", "cmsg_" + randomHex(10));
    const std::string msg_type = jsonStr(cmd, "msg_type", "text");

    if (msg_type != "text" && msg_type != "markdown" && msg_type != "media") {
      emitCommandResult(req_id, false, {}, "Unsupported message type.");
      return;
    }
    if (cid.empty() || content.empty()) {
      emitCommandResult(req_id, false, {},
                        "conversation_id and content are required.");
      return;
    }

    // Optimistically persist in local SQLite + persistent outbox immediately
    const int64_t created_at = nowMs();
    LocalMessage local;
    local.client_msg_id = client_msg_id;
    local.message_id = client_msg_id;
    local.conversation_id = cid;
    local.seq = 0;
    local.sender_id = jsonStr(current_user_, "user_id");
    local.sender_type = "user";
    local.type = msg_type;
    local.content = content;
    local.metadata_json = jsonStr(cmd, "metadata_json");
    local.created_at = created_at;
    local.delivery_state = "pending";
    store_->upsertMessage(local);

    OutboxItem item;
    item.client_msg_id = client_msg_id;
    item.conversation_id = cid;
    item.type = msg_type;
    item.content = content;
    item.metadata_json = local.metadata_json;
    item.attempts = 0;
    item.next_retry_at = created_at + 30'000;
    item.created_at = created_at;
    store_->enqueueOutbox(item);
    emitSnapshot();

    outbox_executor_.post([this, req_id, generation, item]() {
      deliverOutboxItem(generation, item, req_id);
    });
    return;
  }

  emitCommandResult(req_id, false, {}, "Unknown command type: " + type);
}

}  // namespace stratchat
