#include "engine/engine.hpp"

#include <algorithm>

#include "engine/engine_internal.hpp"
#include "util/json_safe.hpp"

namespace stratchat {

std::string CoreEngine::toWsUrl(const std::string& path) const {
  std::string url = api_->baseUrl();
  if (url.rfind("https://", 0) == 0) {
    url.replace(0, 8, "wss://");
  } else if (url.rfind("http://", 0) == 0) {
    url.replace(0, 7, "ws://");
  }
  return url + path;
}

void CoreEngine::connectInboxWs() {
  std::string access;
  {
    std::lock_guard<std::mutex> lk(state_mu_);
    access = access_token_;
  }
  if (access.empty()) return;
  const auto generation = session_generation_.load();
  inbox_ws_->connect(
      toWsUrl("/api/v1/inbox/ws"),
      access,
      [this, generation](const std::string& raw) {
        executor_.post([this, raw, generation]() {
          if (generation == session_generation_.load()) handleWsFrame(raw, true);
        });
      },
      [this, generation](bool connected) {
        executor_.post([this, connected, generation]() {
          if (generation != session_generation_.load() || !started_) return;
          int64_t expires = 0;
          {
            std::lock_guard<std::mutex> lk(state_mu_);
            expires = token_expires_at_;
            inbox_connected_ = connected;
          }
          if (!connected && expires <= nowMs() + 30000 && nowMs() >= next_socket_refresh_) {
            next_socket_refresh_ = nowMs() + 15000;
            sync_executor_.post([this, generation]() {
              tryRefreshAccessToken(generation);
            });
          }
          emitEvent("connection_state",
                    {{"channel", "inbox"}, {"connected", connected}});
        });
      });
}

void CoreEngine::connectConversationWs(const std::string& conversation_id) {
  std::string access;
  {
    std::lock_guard<std::mutex> lk(state_mu_);
    access = access_token_;
  }
  if (access.empty() || conversation_id.empty()) return;
  const auto generation = session_generation_.load();
  const std::string path = "/api/v1/conversations/" + conversation_id + "/ws";
  conv_ws_->connect(
      toWsUrl(path),
      access,
      [this, generation](const std::string& raw) {
        executor_.post([this, raw, generation]() {
          if (generation == session_generation_.load()) handleWsFrame(raw, false);
        });
      },
      [this, generation](bool connected) {
        executor_.post([this, connected, generation]() {
          if (generation != session_generation_.load() || !started_) return;
          int64_t expires = 0;
          {
            std::lock_guard<std::mutex> lk(state_mu_);
            expires = token_expires_at_;
            conversation_connected_ = connected;
            if (!connected) pending_read_ = 0;
          }
          if (!connected && expires <= nowMs() + 30000 && nowMs() >= next_socket_refresh_) {
            next_socket_refresh_ = nowMs() + 15000;
            sync_executor_.post([this, generation]() {
              tryRefreshAccessToken(generation);
            });
          }
          emitEvent("connection_state",
                    {{"channel", "conversation"}, {"connected", connected}});
        });
      });
}

void CoreEngine::handleWsFrame(const std::string& raw, bool is_inbox) {
  std::string access;
  {
    std::lock_guard<std::mutex> lk(state_mu_);
    access = access_token_;
  }
  if (!started_ || access.empty()) return;
  auto frame = nlohmann::json::parse(raw, nullptr, false);
  if (frame.is_discarded() || !frame.is_object()) return;

  const std::string event = jsonStr(frame, "event");
  const auto payload = jsonObj(frame, "payload");

  if (event == "session.revoked" && is_inbox) {
    clearSession();
    return;
  }
  if (event == "inbox.connected" && is_inbox) {
    inbox_ws_->sendText(foreground_ ? "foreground" : "background");
    scheduleSyncConversations(true);
    scheduleOutboxFlush(/*reset_backoff=*/true);
    return;
  }

  if (event == "conversation.connected") {
    const auto cid = jsonStr(payload, "conversation_id");
    if (cid == active_conversation_id_) {
      if (jsonInt64(payload, "latest_seq") > synced_seq_) {
        scheduleSyncConversationMessages(cid, conversation_generation_, synced_seq_);
      } else {
        markRead(cid, synced_seq_);
      }
    }
    return;
  }
  if (event == "conversation.read") {
    if (is_inbox || jsonStr(payload, "user_id") == jsonStr(current_user_, "user_id")) {
      const auto cid = jsonStr(payload, "conversation_id");
      const auto seq = jsonInt64(payload, "last_read_seq");
      if (cid == active_conversation_id_) last_read_ = std::max(last_read_, seq);
      if (store_->applyRead(cid, seq)) emitSnapshot();
    }
    return;
  }
  if (event == "conversation.visibility" && is_inbox) {
    scheduleSyncConversations();
    return;
  }
  if (event == "message.created" && !payload.empty()) {
    LocalMessage msg;
    msg.seq = jsonInt64(payload, "seq", 0);
    msg.message_id = jsonStr(payload, "message_id");
    msg.client_msg_id = jsonStr(payload, "client_msg_id", msg.message_id);
    msg.conversation_id = jsonStr(payload, "conversation_id");
    msg.sender_id = jsonStr(payload, "sender_id");
    msg.sender_type = jsonStr(payload, "sender_type", "user");
    msg.type = jsonStr(payload, "type", "text");
    msg.content = jsonStr(payload, "content");
    msg.metadata_json = jsonStr(payload, "metadata_json");
    msg.created_at = jsonInt64(payload, "created_at", nowMs());
    msg.delivery_state = "sent";
    if (!msg.client_msg_id.empty()) {
      store_->upsertMessage(msg);
      store_->removeOutbox(msg.client_msg_id);
    }
    if (!store_->applyMessage(msg, jsonStr(current_user_, "user_id")) && is_inbox)
      scheduleSyncConversations();
    emitSnapshot();
    emitEvent("message_received", nlohmann::json(msg));
    if (msg.conversation_id == active_conversation_id_) {
      if (msg.seq == synced_seq_ + 1) synced_seq_ = msg.seq;
      if (msg.seq > synced_seq_) {
        scheduleSyncConversationMessages(msg.conversation_id, conversation_generation_, synced_seq_);
      } else {
        markRead(msg.conversation_id, msg.seq);
      }
    }
    return;
  }

  if (event == "message.ack" && !payload.empty()) {
    store_->markPendingAck(jsonStr(payload, "client_msg_id"),
                           jsonStr(payload, "message_id"),
                           jsonInt64(payload, "seq", 0));
    emitSnapshot();
    emitEvent("message_ack", payload);
    return;
  }

  if (event == "sync.batch" && !payload.empty()) {
    if (payload.contains("messages") && payload["messages"].is_array()) {
      for (const auto& item : payload["messages"]) {
        LocalMessage msg;
        msg.seq = jsonInt64(item, "seq", 0);
        msg.message_id = jsonStr(item, "message_id");
        msg.client_msg_id = jsonStr(item, "client_msg_id", msg.message_id);
        msg.conversation_id = jsonStr(item, "conversation_id");
        msg.sender_id = jsonStr(item, "sender_id");
        msg.sender_type = jsonStr(item, "sender_type", "user");
        msg.type = jsonStr(item, "type", "text");
        msg.content = jsonStr(item, "content");
        msg.metadata_json = jsonStr(item, "metadata_json");
        msg.created_at = jsonInt64(item, "created_at", 0);
        msg.delivery_state = "sent";
        if (!msg.client_msg_id.empty()) {
          store_->upsertMessage(msg);
        }
      }
      emitSnapshot();
    }
    return;
  }

  if (event.rfind("friend.", 0) == 0) {
    scheduleSyncFriends();
    emitEvent(event, payload);
    return;
  }

  if (event == "conversation.created" || event == "conversation.members" ||
      event == "conversation.updated") {
    scheduleSyncConversations();
    emitEvent(event, payload);
    return;
  }
}

void CoreEngine::scheduleSyncFriends() {
  const auto generation = session_generation_.load();
  sync_executor_.post([this, generation]() {
    syncFriendsNetwork(generation);
  });
}

void CoreEngine::scheduleSyncConversations(bool reconcile_active) {
  const auto generation = session_generation_.load();
  sync_executor_.post([this, generation, reconcile_active]() {
    syncConversationsNetwork(generation, reconcile_active);
  });
}

void CoreEngine::scheduleSyncConversationMessages(const std::string& cid,
                                                  uint64_t conv_gen,
                                                  int64_t since_seq) {
  if (cid.empty()) return;
  const auto generation = session_generation_.load();
  sync_executor_.post([this, generation, conv_gen, cid, since_seq]() {
    syncConversationMessagesNetwork(generation, conv_gen, cid, since_seq);
  });
}

void CoreEngine::syncFriendsNetwork(uint64_t generation) {
  if (generation != session_generation_.load()) return;
  auto res = authedRequest(generation, "GET", "/api/v1/friends");
  if (generation != session_generation_.load()) return;
  if (res.ok() && res.body.is_object()) {
    store_->upsertFriendsJson(res.body);
    executor_.post([this, generation]() {
      if (generation == session_generation_.load()) emitSnapshot();
    });
  }
}

void CoreEngine::syncConversationsNetwork(uint64_t generation, bool reconcile_active) {
  if (generation != session_generation_.load()) return;
  auto res = authedRequest(generation, "GET", "/api/v1/conversations");
  if (generation != session_generation_.load()) return;
  if (res.ok() && res.body.contains("conversations")) {
    const auto chats = res.body["conversations"];
    store_->upsertConversationsJson(chats);
    executor_.post([this, generation, reconcile_active, chats]() {
      if (generation != session_generation_.load()) return;
      emitSnapshot();
      if (reconcile_active && !active_conversation_id_.empty()) {
        for (const auto& row : chats) {
          if (jsonStr(row, "conversation_id") != active_conversation_id_) continue;
          last_read_ = std::max(last_read_, jsonInt64(row, "last_read_seq"));
          const auto latest = jsonInt64(row, "latest_seq", -1);
          if (latest == synced_seq_) {
            markRead(active_conversation_id_, synced_seq_);
          } else {
            if (latest - synced_seq_ >= page_size_) synced_seq_ = 0;
            scheduleSyncConversationMessages(active_conversation_id_, conversation_generation_,
                                             synced_seq_);
          }
          break;
        }
      }
    });
  } else if (reconcile_active) {
    executor_.post([this, generation]() {
      if (generation != session_generation_.load() || active_conversation_id_.empty()) return;
      scheduleSyncConversationMessages(active_conversation_id_, conversation_generation_,
                                       synced_seq_);
    });
  }
}

bool CoreEngine::loadPageNetwork(uint64_t generation, const std::string& cid, int64_t before) {
  if (generation != session_generation_.load()) return false;
  const std::string cursor = before > 0 ? std::to_string(before) : "latest";
  auto res = authedRequest(generation, "GET", "/api/v1/conversations/" + cid +
                           "/messages?limit=" + std::to_string(page_size_) + "&before_seq=" + cursor);
  if (generation != session_generation_.load()) return false;
  if (!res.ok()) {
    const auto err = extractHttpError(res);
    executor_.post([this, generation, err]() {
      if (generation == session_generation_.load()) emitEvent("sync_error", {{"message", err}});
    });
    return false;
  }
  for (const auto& item : jsonArr(res.body, "messages")) {
    auto msg = item.get<LocalMessage>();
    msg.conversation_id = cid;
    if (msg.client_msg_id.empty()) msg.client_msg_id = msg.message_id;
    if (!msg.client_msg_id.empty()) store_->upsertMessage(msg);
  }
  return true;
}

void CoreEngine::syncConversationMessagesNetwork(uint64_t generation,
                                                 uint64_t conv_gen,
                                                 const std::string& cid,
                                                 int64_t since_seq) {
  if (cid.empty() || generation != session_generation_.load()) return;
  int64_t reached = since_seq;
  if (!reached) {
    if (!loadPageNetwork(generation, cid, 0)) return;
    reached = store_->latestSeq(cid);
  } else {
    // Only advance past confirmed pages. Live frames may already be in SQLite.
    while (generation == session_generation_.load()) {
      auto res = authedRequest(generation, "GET", "/api/v1/conversations/" + cid +
                               "/messages?limit=200&since_seq=" + std::to_string(reached));
      if (generation != session_generation_.load()) return;
      if (!res.ok()) {
        const auto err = extractHttpError(res);
        executor_.post([this, generation, err]() {
          if (generation == session_generation_.load()) emitEvent("sync_error", {{"message", err}});
        });
        return;
      }
      const auto previous = reached;
      for (const auto& item : jsonArr(res.body, "messages")) {
        auto msg = item.get<LocalMessage>();
        msg.conversation_id = cid;
        if (msg.client_msg_id.empty()) msg.client_msg_id = msg.message_id;
        if (!msg.client_msg_id.empty()) store_->upsertMessage(msg);
        reached = std::max(reached, msg.seq);
      }
      if (reached <= previous || reached >= jsonInt64(res.body, "latest_seq")) break;
    }
  }
  executor_.post([this, generation, conv_gen, cid, reached]() {
    if (generation != session_generation_.load() ||
        conv_gen != conversation_generation_ ||
        cid != active_conversation_id_) return;
    synced_seq_ = std::max(synced_seq_, reached);
    emitSnapshot();
    markRead(cid, synced_seq_);
  });
}

void CoreEngine::markRead(const std::string& cid, int64_t seq) {
  if (!foreground_ || cid != active_conversation_id_ || seq <= std::max(last_read_, pending_read_)) return;
  nlohmann::json body = {{"last_read_seq", seq}};
  if (conversation_connected_ && conv_ws_->sendText(nlohmann::json{
          {"event", "conversation.read"}, {"payload", body}}.dump())) {
    pending_read_ = seq;
    return;
  }
  pending_read_ = seq;
  const auto generation = session_generation_.load();
  const auto conv_gen = conversation_generation_;
  sync_executor_.post([this, generation, conv_gen, cid, seq, body]() {
    auto res = authedRequest(generation, "POST", "/api/v1/conversations/" + cid + "/read", &body);
    if (generation != session_generation_.load()) return;
    if (res.ok()) {
      const auto acked = jsonInt64(res.body, "last_read_seq", seq);
      const bool changed = store_->applyRead(cid, acked);
      executor_.post([this, generation, conv_gen, cid, acked, changed]() {
        if (generation != session_generation_.load()) return;
        if (conv_gen == conversation_generation_ && cid == active_conversation_id_) {
          last_read_ = std::max(last_read_, acked);
        }
        if (changed) emitSnapshot();
      });
    } else {
      executor_.post([this, generation, conv_gen, cid, seq]() {
        if (generation == session_generation_.load() &&
            conv_gen == conversation_generation_ &&
            cid == active_conversation_id_ && pending_read_ == seq) {
          pending_read_ = last_read_;
        }
      });
    }
  });
}


}  // namespace stratchat
