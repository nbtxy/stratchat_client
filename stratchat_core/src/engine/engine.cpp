#include "engine/engine.hpp"

#include <spdlog/spdlog.h>

#include "engine/engine_internal.hpp"
#include "util/json_safe.hpp"

namespace stratchat {

CoreEngine::CoreEngine(EngineConfig config, EventEmitter emitter)
    : config_(std::move(config)),
      emitter_(std::move(emitter)),
      store_(std::make_unique<LocalStore>(config_.data_dir + "/stratchat-im.db")),
      api_(std::make_unique<ApiClient>(config_.api_base_url)),
      inbox_ws_(std::make_unique<WsSession>()),
      conv_ws_(std::make_unique<WsSession>()) {
  config_.device_id = ensureDeviceId();

  if (auto origin = store_->getMeta("session_origin"); origin && *origin != api_->baseUrl()) {
    store_->clearUserData();
  }
  store_->setMeta("session_origin", api_->baseUrl());
  // Restore cached session & user metadata if present
  if (auto cached_user = store_->getMeta("current_user")) {
    auto parsed = nlohmann::json::parse(*cached_user, nullptr, false);
    if (!parsed.is_discarded()) current_user_ = std::move(parsed);
  }
  if (auto at = store_->getMeta("access_token")) access_token_ = *at;
  if (auto rt = store_->getMeta("refresh_token")) refresh_token_ = *rt;
  if (auto exp = store_->getMeta("token_expires_at")) {
    try {
      token_expires_at_ = std::stoll(*exp);
    } catch (...) {
      token_expires_at_ = 0;
    }
  }
  if (config_.external_token_storage) {
    if (!config_.saved_refresh_token.empty()) {
      refresh_token_ = std::move(config_.saved_refresh_token);
    }
    // Upgrade existing SQLite sessions on the next successful refresh.
    access_token_.clear();
    token_expires_at_ = 0;
  }
  if (!access_token_.empty()) {
    api_->setAccessToken(access_token_);
  }
  outbox_timer_ = std::thread([this]() { runOutboxTimer(); });
}

CoreEngine::~CoreEngine() {
  alive_->store(false);
  {
    std::lock_guard<std::mutex> lk(outbox_mu_);
    outbox_stop_ = true;
  }
  outbox_cv_.notify_all();
  if (outbox_timer_.joinable()) {
    outbox_timer_.join();
  }
  stop();
  executor_.drain();
  outbox_executor_.shutdown();
  sync_executor_.shutdown();
  executor_.shutdown();
}

std::string CoreEngine::ensureDeviceId() {
  if (!config_.device_id.empty()) {
    store_->setMeta("device_id", config_.device_id);
    return config_.device_id;
  }
  if (auto existing = store_->getMeta("device_id")) {
    return *existing;
  }
  std::string generated = "dev_" + randomHex(12);
  store_->setMeta("device_id", generated);
  return generated;
}

void CoreEngine::start() {
  executor_.post([this]() {
    started_ = true;
    const auto generation = session_generation_.load();
    std::string access;
    std::string refresh;
    int64_t expires = 0;
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      access = access_token_;
      refresh = refresh_token_;
      expires = token_expires_at_;
    }
    emitSnapshot();
    if (!access.empty() || !refresh.empty()) {
      const bool needs_refresh = access.empty() || expires <= nowMs() + 60'000;
      if (!access.empty() && !needs_refresh) {
        connectInboxWs();
      }
      sync_executor_.post([this, generation, needs_refresh]() {
        if (generation != session_generation_.load()) return;
        if (needs_refresh) {
          tryRefreshAccessToken(generation);
        }
        std::string ready_access;
        {
          std::lock_guard<std::mutex> lk(state_mu_);
          ready_access = access_token_;
        }
        if (ready_access.empty() || generation != session_generation_.load()) {
          executor_.post([this, generation]() {
            if (generation == session_generation_.load()) emitSnapshot();
          });
          return;
        }
        executor_.post([this, generation]() {
          if (!started_ || generation != session_generation_.load()) return;
          if (!inbox_ws_->isConnected()) connectInboxWs();
          if (!active_conversation_id_.empty() && !conv_ws_->isConnected()) {
            connectConversationWs(active_conversation_id_);
          }
          scheduleOutboxFlush(/*reset_backoff=*/true);
        });
        syncFriendsNetwork(generation);
        syncConversationsNetwork(generation, /*reconcile_active=*/true);
      });
    }
  });
}

void CoreEngine::stop() {
  executor_.post([this]() {
    started_ = false;
    inbox_ws_->disconnect();
    conv_ws_->disconnect();
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      inbox_connected_ = false;
      conversation_connected_ = false;
    }
  });
}

void CoreEngine::dispatch(std::string cmd_json) {
  executor_.post([this, raw = std::move(cmd_json)]() {
    auto parsed = nlohmann::json::parse(raw, nullptr, false);
    if (parsed.is_discarded() || !parsed.is_object()) {
      emitEvent("error", {{"code", "invalid_command"},
                          {"message", "Command must be a valid JSON object."}});
      return;
    }
    try {
      handleCommand(parsed);
    } catch (const std::exception& ex) {
      emitCommandResult(jsonStr(parsed, "id"), false, {}, ex.what());
    }
  });
}

std::string CoreEngine::cachedMessagesJson(const std::string& origin, const std::string& user,
                                           const std::string& cid) {
  std::vector<LocalMessage> page;
  {
    // Same lock order as getSnapshotJson. Never wait on the network executor.
    std::lock_guard<std::mutex> lk(state_mu_);
    if (cid.empty() || user.empty() || origin != config_.api_base_url ||
        (access_token_.empty() && refresh_token_.empty()) ||
        jsonStr(current_user_, "user_id") != user) return "[]";
    page = store_->listMessages(cid, 0, page_size_, true);
  }
  return nlohmann::json(page).dump();
}

std::string CoreEngine::getSnapshotJson() {
  std::lock_guard<std::mutex> lk(state_mu_);
  nlohmann::json snap = {
      {"authenticated", !current_user_.is_null() && (!access_token_.empty() || !refresh_token_.empty())},
      {"user", current_user_},
      {"device_id", config_.device_id},
      {"platform", config_.platform},
      {"network_stats", {{"http", api_->networkStats()}, {"inbox", inbox_ws_->networkStats()},
                         {"conversation", conv_ws_->networkStats()}}},
      {"inbox_connected", inbox_connected_},
      {"conversation_connected", conversation_connected_},
      {"active_conversation_id", active_conversation_id_},
      {"friends", store_->getFriendsJson()},
      {"conversations", store_->listConversationsJson()},
  };
  if (!active_conversation_id_.empty()) {
    snap["active_messages"] =
        store_->listMessages(active_conversation_id_, 0, message_limit_, true);
  } else {
    snap["active_messages"] = nlohmann::json::array();
  }
  return snap.dump();
}

void CoreEngine::notifyNetworkChanged() {
  executor_.post([this]() {
    if (!started_) return;
    const auto generation = session_generation_.load();
    std::string access;
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      access = access_token_;
    }
    if (!access.empty()) {
      connectInboxWs();
      if (!active_conversation_id_.empty()) {
        connectConversationWs(active_conversation_id_);
      }
      scheduleOutboxFlush(/*reset_backoff=*/true);
      return;
    }
    sync_executor_.post([this, generation]() {
      if (generation != session_generation_.load() || !tryRefreshAccessToken(generation)) return;
      executor_.post([this, generation]() {
        if (!started_ || generation != session_generation_.load()) return;
        connectInboxWs();
        if (!active_conversation_id_.empty()) {
          connectConversationWs(active_conversation_id_);
        }
        scheduleOutboxFlush(/*reset_backoff=*/true);
      });
    });
  });
}

void CoreEngine::setForeground(bool foreground) {
  executor_.post([this, foreground]() {
    foreground_ = foreground;
    if (inbox_ws_->isConnected()) inbox_ws_->sendText(foreground ? "foreground" : "background");
    if (!foreground || !started_) return;
    const auto generation = session_generation_.load();
    std::string access;
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      access = access_token_;
    }
    if (!access.empty()) {
      scheduleSyncConversations(true);
      scheduleOutboxFlush(/*reset_backoff=*/true);
      return;
    }
    sync_executor_.post([this, generation]() {
      if (generation != session_generation_.load() || !tryRefreshAccessToken(generation)) return;
      executor_.post([this, generation]() {
        if (!started_ || generation != session_generation_.load()) return;
        connectInboxWs();
        scheduleOutboxFlush(/*reset_backoff=*/true);
      });
      syncFriendsNetwork(generation);
      syncConversationsNetwork(generation, true);
    });
  });
}

void CoreEngine::emitEvent(const std::string& type,
                           const nlohmann::json& payload) {
  if (!emitter_) return;
  nlohmann::json evt = {
      {"v", 1}, {"type", type}, {"ts", nowMs()}, {"payload", payload}};
  emitter_(evt.dump());
}

void CoreEngine::emitCommandResult(const std::string& req_id,
                                   bool ok,
                                   const nlohmann::json& data,
                                   const std::string& error) {
  emitEvent("command_result", {{"id", req_id},
                               {"ok", ok},
                               {"data", data},
                               {"error", error}});
}

void CoreEngine::emitSnapshot() {
  auto snap = nlohmann::json::parse(getSnapshotJson(), nullptr, false);
  if (!snap.is_discarded()) {
    emitEvent("snapshot", snap);
  }
}

bool CoreEngine::persistTokens(uint64_t generation,
                               const std::string& access_token,
                               const std::string& refresh_token,
                               int64_t expires_at) {
  {
    std::lock_guard<std::mutex> lk(state_mu_);
    if (generation != session_generation_.load()) return false;
    access_token_ = access_token;
    refresh_token_ = refresh_token;
    token_expires_at_ = expires_at;
  }
  const auto origin = api_->baseUrl();
  api_->setAccessToken(access_token);
  store_->setMeta("session_origin", origin);
  inbox_ws_->updateAccessToken(access_token);
  conv_ws_->updateAccessToken(access_token);
  if (config_.external_token_storage) {
    store_->clearSessionTokens();
  } else {
    store_->setMeta("access_token", access_token);
    store_->setMeta("refresh_token", refresh_token);
    store_->setMeta("token_expires_at", std::to_string(expires_at));
  }
  // Notify Apple/OS shell so it can mirror refresh_token into Keychain
  executor_.post([this, generation, origin, refresh_token, expires_at]() {
    if (generation != session_generation_.load()) return;
    emitEvent("session_tokens_updated",
              {{"origin", origin},
               {"refresh_token", refresh_token},
               {"expires_at", expires_at}});
  });
  return true;
}

void CoreEngine::clearSession() {
    ++session_generation_;
    ++conversation_generation_;
    inbox_ws_->disconnect();
    conv_ws_->disconnect();
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      access_token_.clear();
      refresh_token_.clear();
      token_expires_at_ = 0;
      current_user_ = nullptr;
      active_conversation_id_.clear();
      inbox_connected_ = false;
      conversation_connected_ = false;
      synced_seq_ = 0;
      last_read_ = 0;
      pending_read_ = 0;
    }
    api_->setAccessToken("");
    store_->clearUserData();
    emitSnapshot();
    emitEvent("session_cleared", {{"origin", api_->baseUrl()}});
}

bool CoreEngine::tryRefreshAccessToken(uint64_t generation) {
  if (generation != session_generation_.load()) return false;
  std::string refresh;
  {
    std::lock_guard<std::mutex> lk(state_mu_);
    refresh = refresh_token_;
  }
  if (refresh.empty()) return false;
  auto res =
      api_->post("/api/v1/auth/refresh", {{"refresh_token", refresh}});
  if (generation != session_generation_.load()) return false;
  if (!res.ok() || !res.body.contains("access_token")) {
    if (res.status == 401) {
      executor_.post([this, generation]() {
        if (generation == session_generation_.load()) clearSession();
      });
    }
    spdlog::warn("Refresh token failed: status={}", res.status);
    return false;
  }
  return persistTokens(generation,
                       jsonStr(res.body, "access_token"),
                       jsonStr(res.body, "refresh_token", refresh),
                       jsonInt64(res.body, "expires_at", 0));
}

HttpResponse CoreEngine::authedRequest(uint64_t generation,
                                       const std::string& method,
                                       const std::string& path,
                                       const nlohmann::json* payload) {
  if (generation != session_generation_.load()) {
    HttpResponse res;
    res.error = "session_changed";
    return res;
  }
  int64_t expires = 0;
  std::string access;
  {
    std::lock_guard<std::mutex> lk(state_mu_);
    expires = token_expires_at_;
    access = access_token_;
  }
  if (access.empty() || (expires > 0 && expires <= nowMs() + 30'000)) {
    tryRefreshAccessToken(generation);
  }
  if (generation != session_generation_.load()) {
    HttpResponse res;
    res.error = "session_changed";
    return res;
  }
  auto res = api_->request(method, path, payload);
  if (res.status == 401 && tryRefreshAccessToken(generation)) {
    res = api_->request(method, path, payload);
  }
  return res;
}


}  // namespace stratchat
