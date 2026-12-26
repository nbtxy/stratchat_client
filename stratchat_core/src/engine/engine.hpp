#pragma once

#include <atomic>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <nlohmann/json.hpp>
#include <string>
#include <thread>

#include "engine/executor.hpp"
#include "net/api_client.hpp"
#include "net/ws_session.hpp"
#include "storage/local_store.hpp"


namespace stratchat {

struct EngineConfig {
  std::string data_dir;
  std::string api_base_url = "https://stratchat.app";
  std::string platform = "cli";
  std::string device_id;
  std::string device_name;
  bool external_token_storage = false;
  std::string saved_refresh_token;
};

class CoreEngine {
 public:
  using EventEmitter = std::function<void(const std::string& event_json)>;

  CoreEngine(EngineConfig config, EventEmitter emitter);
  ~CoreEngine();

  void start();
  void stop();
  void dispatch(std::string cmd_json);
  std::string getSnapshotJson();
  std::string cachedMessagesJson(const std::string& origin, const std::string& user,
                                 const std::string& cid);
  void notifyNetworkChanged();
  void setForeground(bool foreground);

 private:
  void handleCommand(const nlohmann::json& cmd);
  void emitEvent(const std::string& type, const nlohmann::json& payload);
  void emitCommandResult(const std::string& req_id,
                         bool ok,
                         const nlohmann::json& data,
                         const std::string& error = "");
  void emitSnapshot();

  // Auth & refresh (run on sync_executor_)
  HttpResponse authedRequest(uint64_t generation,
                             const std::string& method,
                             const std::string& path,
                             const nlohmann::json* payload = nullptr);
  bool tryRefreshAccessToken(uint64_t generation);
  bool persistTokens(uint64_t generation,
                     const std::string& access_token,
                     const std::string& refresh_token,
                     int64_t expires_at);

  // Realtime WS (run on executor_)
  std::string toWsUrl(const std::string& path) const;
  void connectInboxWs();
  void connectConversationWs(const std::string& conversation_id);
  void handleWsFrame(const std::string& raw, bool is_inbox);

  // Sync helpers
  void clearSession();
  void scheduleSyncFriends();
  void scheduleSyncConversations(bool reconcile_active = false);
  void scheduleSyncConversationMessages(const std::string& cid, uint64_t conv_gen,
                                        int64_t since_seq);
  void syncFriendsNetwork(uint64_t generation);
  void syncConversationsNetwork(uint64_t generation, bool reconcile_active);
  bool loadPageNetwork(uint64_t generation, const std::string& cid, int64_t before);
  void syncConversationMessagesNetwork(uint64_t generation, uint64_t conv_gen,
                                       const std::string& cid, int64_t since_seq);
  void markRead(const std::string& cid, int64_t seq);
  void scheduleOutboxFlush(bool reset_backoff = false);
  void flushOutboxNetwork(uint64_t generation);
  void deliverOutboxItem(uint64_t generation, const OutboxItem& item,
                         const std::string& req_id = "");
  void wakeOutboxTimer();
  void runOutboxTimer();
  static constexpr int page_size_ = 50;
  static constexpr int max_outbox_attempts_ = 5;
  int message_limit_ = page_size_;
  int64_t synced_seq_ = 0;
  int64_t last_read_ = 0;
  int64_t pending_read_ = 0;
  std::string ensureDeviceId();

  EngineConfig config_;
  EventEmitter emitter_;
  std::unique_ptr<LocalStore> store_;
  std::unique_ptr<ApiClient> api_;
  std::unique_ptr<WsSession> inbox_ws_;
  std::unique_ptr<WsSession> conv_ws_;
  SerialExecutor executor_;
  SerialExecutor sync_executor_;
  SerialExecutor outbox_executor_;

  std::mutex outbox_mu_;
  std::condition_variable outbox_cv_;
  bool outbox_stop_ = false;
  std::thread outbox_timer_;

  mutable std::mutex state_mu_;
  std::shared_ptr<std::atomic<bool>> alive_ =
      std::make_shared<std::atomic<bool>>(true);
  bool started_ = false;
  bool foreground_ = true;
  bool inbox_connected_ = false;
  bool conversation_connected_ = false;
  std::string active_conversation_id_;

  std::string access_token_;
  std::string refresh_token_;
  int64_t token_expires_at_ = 0;
  int64_t next_socket_refresh_ = 0;
  std::atomic<uint64_t> session_generation_{0};
  uint64_t conversation_generation_ = 0;
  nlohmann::json current_user_ = nullptr;
};

}  // namespace stratchat
