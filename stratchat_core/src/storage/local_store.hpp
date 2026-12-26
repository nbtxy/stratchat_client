#pragma once

#include <SQLiteCpp/SQLiteCpp.h>
#include <cstdint>
#include <memory>
#include <mutex>
#include <nlohmann/json.hpp>
#include <optional>
#include <string>
#include <vector>

namespace stratchat {

struct LocalMessage {
  int64_t seq = 0;
  std::string message_id;
  std::string client_msg_id;
  std::string conversation_id;
  std::string sender_id;
  std::string sender_type = "user";
  std::string type = "text";
  std::string content;
  std::string metadata_json;
  int64_t created_at = 0;
  std::string delivery_state = "sent"; // pending | sent | failed
};

NLOHMANN_DEFINE_TYPE_NON_INTRUSIVE_WITH_DEFAULT(
    LocalMessage,
    seq,
    message_id,
    client_msg_id,
    conversation_id,
    sender_id,
    sender_type,
    type,
    content,
    metadata_json,
    created_at,
    delivery_state)

struct ChatCache {
  int64_t latest = -1;  // Unknown until the conversation list is available.
  int64_t read = 0;
  int64_t cursor = 0;
};

struct OutboxItem {
  std::string client_msg_id;
  std::string conversation_id;
  std::string type = "text";
  std::string content;
  std::string metadata_json;
  int attempts = 0;
  int64_t next_retry_at = 0;
  std::string last_error;
  int64_t created_at = 0;
};

class LocalStore {
 public:
  explicit LocalStore(const std::string& db_path);

  void setMeta(const std::string& key, const std::string& value);
  std::optional<std::string> getMeta(const std::string& key);
  void removeMeta(const std::string& key);

  void upsertConversationsJson(const nlohmann::json& conversations);
  nlohmann::json listConversationsJson();

  void upsertFriendsJson(const nlohmann::json& friends_payload);
  nlohmann::json getFriendsJson();

  bool applyMessage(const LocalMessage& msg, const std::string& self);
  bool applyRead(const std::string& cid, int64_t seq);
  void upsertMessage(const LocalMessage& msg);
  void markPendingFailed(const std::string& client_msg_id);
  void markPendingAck(const std::string& client_msg_id,
                      const std::string& message_id,
                      int64_t seq);
  void enqueueOutbox(const OutboxItem& item);
  void removeOutbox(const std::string& client_msg_id);
  void markOutboxRetry(const std::string& client_msg_id,
                       int attempts,
                       int64_t next_retry_at,
                       const std::string& last_error);
  std::vector<OutboxItem> listDueOutbox(int64_t now_ms, int limit = 20);
  std::optional<int64_t> nextOutboxRetryAt();
  void resetOutboxBackoff();
  bool deleteLocalFailedMessage(const std::string& client_msg_id);
  bool markMessagePending(const std::string& client_msg_id);
  std::vector<LocalMessage> listMessages(const std::string& conversation_id,
                                         int64_t since_seq = 0,
                                         int limit = 100, bool contiguous = false);
  ChatCache chatCache(const std::string& cid, int page_size);
  int64_t latestSeq(const std::string& conversation_id);

  void clearSessionTokens();
  void clearUserData();

 private:
  void initSchema();
  mutable std::mutex db_mu_;
  std::unique_ptr<SQLite::Database> db_;
};

}  // namespace stratchat
