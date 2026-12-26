#include "storage/local_store.hpp"

#include <filesystem>
#include <algorithm>

#include "util/json_safe.hpp"

namespace stratchat {

LocalStore::LocalStore(const std::string& db_path) {
  std::filesystem::path p(db_path);
  if (p.has_parent_path()) {
    std::filesystem::create_directories(p.parent_path());
  }
  db_ = std::make_unique<SQLite::Database>(
      db_path, SQLite::OPEN_READWRITE | SQLite::OPEN_CREATE);
  db_->exec("PRAGMA journal_mode = WAL;");
  db_->exec("PRAGMA synchronous = NORMAL;");
  initSchema();
}

void LocalStore::initSchema() {
  db_->exec(R"SQL(
    CREATE TABLE IF NOT EXISTS kv_meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS conversations (
      conversation_id TEXT PRIMARY KEY,
      updated_at INTEGER NOT NULL,
      payload_json TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS messages (
      client_msg_id TEXT PRIMARY KEY,
      message_id TEXT NOT NULL,
      conversation_id TEXT NOT NULL,
      seq INTEGER NOT NULL,
      sender_id TEXT NOT NULL,
      sender_type TEXT NOT NULL,
      type TEXT NOT NULL,
      content TEXT NOT NULL,
      metadata_json TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      delivery_state TEXT NOT NULL DEFAULT 'sent'
    );
    CREATE INDEX IF NOT EXISTS idx_messages_conv_seq
      ON messages (conversation_id, seq, created_at);
    CREATE TABLE IF NOT EXISTS outbox (
      client_msg_id TEXT PRIMARY KEY,
      conversation_id TEXT NOT NULL,
      type TEXT NOT NULL,
      content TEXT NOT NULL,
      metadata_json TEXT NOT NULL DEFAULT '',
      attempts INTEGER NOT NULL DEFAULT 0,
      next_retry_at INTEGER NOT NULL DEFAULT 0,
      last_error TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_outbox_retry
      ON outbox (next_retry_at, created_at);
    UPDATE messages SET delivery_state = 'failed' WHERE delivery_state = 'pending';
  )SQL");
}

void LocalStore::setMeta(const std::string& key, const std::string& value) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "INSERT INTO kv_meta (key, value) VALUES (?, ?) "
      "ON CONFLICT (key) DO UPDATE SET value = excluded.value");
  stmt.bind(1, key);
  stmt.bind(2, value);
  stmt.exec();
}

std::optional<std::string> LocalStore::getMeta(const std::string& key) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(*db_, "SELECT value FROM kv_meta WHERE key = ?");
  stmt.bind(1, key);
  if (stmt.executeStep()) {
    return stmt.getColumn(0).getString();
  }
  return std::nullopt;
}

void LocalStore::removeMeta(const std::string& key) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(*db_, "DELETE FROM kv_meta WHERE key = ?");
  stmt.bind(1, key);
  stmt.exec();
}

void LocalStore::upsertConversationsJson(const nlohmann::json& conversations) {
  if (!conversations.is_array()) return;
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Transaction tx(*db_);
  SQLite::Statement stmt(
      *db_,
      "INSERT INTO conversations (conversation_id, updated_at, payload_json) "
      "VALUES (?, ?, ?) "
      "ON CONFLICT (conversation_id) DO UPDATE SET "
      "updated_at = excluded.updated_at, payload_json = excluded.payload_json");

  // The conversations endpoint returns the complete membership set.
  db_->exec("DELETE FROM conversations");
  for (const auto& item : conversations) {
    const std::string cid = jsonStr(item, "conversation_id");
    if (cid.empty()) continue;
    stmt.reset();
    stmt.clearBindings();
    stmt.bind(1, cid);
    stmt.bind(2, jsonInt64(item, "updated_at", 0));
    stmt.bind(3, item.dump());
    stmt.exec();
  }
  tx.commit();
}

nlohmann::json LocalStore::listConversationsJson() {
  std::lock_guard<std::mutex> lk(db_mu_);
  nlohmann::json arr = nlohmann::json::array();
  SQLite::Statement stmt(
      *db_,
      "SELECT payload_json FROM conversations ORDER BY updated_at DESC");
  while (stmt.executeStep()) {
    auto parsed =
        nlohmann::json::parse(stmt.getColumn(0).getString(), nullptr, false);
    if (!parsed.is_discarded()) {
      arr.push_back(std::move(parsed));
    }
  }
  return arr;
}

void LocalStore::upsertFriendsJson(const nlohmann::json& friends_payload) {
  setMeta("friends_cache", friends_payload.dump());
}

nlohmann::json LocalStore::getFriendsJson() {
  auto raw = getMeta("friends_cache");
  if (!raw) {
    return nlohmann::json{{"friends", nlohmann::json::array()},
                          {"incoming", nlohmann::json::array()},
                          {"outgoing", nlohmann::json::array()}};
  }
  auto parsed = nlohmann::json::parse(*raw, nullptr, false);
  if (parsed.is_discarded()) {
    return nlohmann::json{{"friends", nlohmann::json::array()},
                          {"incoming", nlohmann::json::array()},
                          {"outgoing", nlohmann::json::array()}};
  }
  return parsed;
}

// One row per conversation. Both the conversation and inbox sockets can deliver
// the same frame, so use the server sequence, never a blind unread increment.
bool LocalStore::applyMessage(const LocalMessage& msg, const std::string& self) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement find(*db_, "SELECT payload_json, substr(?,1,160) FROM conversations WHERE conversation_id=?");
  find.bind(1, msg.content);
  find.bind(2, msg.conversation_id);
  if (!find.executeStep()) return false;
  auto chat = nlohmann::json::parse(find.getColumn(0).getString());
  const auto latest = jsonInt64(chat, "latest_seq");
  if (msg.seq <= latest) return true;
  const auto hidden = jsonInt64(chat, "hidden_through_seq", jsonBool(chat, "is_hidden") ? latest : 0);
  chat["hidden_through_seq"] = hidden;
  const auto read = std::max(jsonInt64(chat, "last_read_seq"), hidden);
  chat["last_preview"] = find.getColumn(1).getString();
  chat["last_sender_id"] = msg.sender_id;
  chat["latest_seq"] = msg.seq;
  chat["updated_at"] = msg.created_at;
  chat["is_hidden"] = false;
  chat["unread_count"] = msg.sender_id == self ? 0 : std::max<int64_t>(0, msg.seq - read);
  SQLite::Statement update(*db_, "UPDATE conversations SET updated_at=?, payload_json=? WHERE conversation_id=?");
  update.bind(1, msg.created_at);
  update.bind(2, chat.dump());
  update.bind(3, msg.conversation_id);
  update.exec();
  return true;
}

bool LocalStore::applyRead(const std::string& cid, int64_t seq) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement find(*db_, "SELECT payload_json FROM conversations WHERE conversation_id=?");
  find.bind(1, cid);
  if (!find.executeStep()) return false;
  auto chat = nlohmann::json::parse(find.getColumn(0).getString());
  if (seq <= jsonInt64(chat, "last_read_seq")) return false;
  chat["last_read_seq"] = seq;
  chat["unread_count"] = std::min(jsonInt64(chat, "unread_count"),
                                   std::max<int64_t>(0, jsonInt64(chat, "latest_seq") - seq));
  SQLite::Statement update(*db_, "UPDATE conversations SET payload_json=? WHERE conversation_id=?");
  update.bind(1, chat.dump());
  update.bind(2, cid);
  update.exec();
  return true;
}

void LocalStore::upsertMessage(const LocalMessage& msg) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "INSERT INTO messages "
      "(client_msg_id, message_id, conversation_id, seq, sender_id, "
      " sender_type, type, content, metadata_json, created_at, delivery_state) "
      "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
      "ON CONFLICT (client_msg_id) DO UPDATE SET "
      "message_id = excluded.message_id, "
      "seq = CASE WHEN excluded.seq > 0 THEN excluded.seq ELSE messages.seq END, "
      "content = excluded.content, "
      "metadata_json = excluded.metadata_json, "
      "delivery_state = excluded.delivery_state "
      "WHERE excluded.delivery_state = 'sent' OR messages.delivery_state != 'sent'");

  stmt.bind(1, msg.client_msg_id);
  stmt.bind(2, msg.message_id);
  stmt.bind(3, msg.conversation_id);
  stmt.bind(4, msg.seq);
  stmt.bind(5, msg.sender_id);
  stmt.bind(6, msg.sender_type);
  stmt.bind(7, msg.type);
  stmt.bind(8, msg.content);
  stmt.bind(9, msg.metadata_json);
  stmt.bind(10, msg.created_at);
  stmt.bind(11, msg.delivery_state);
  stmt.exec();
}

// A late failure must neither undo an acknowledgement nor recreate a row after logout.
void LocalStore::markPendingFailed(const std::string& client_msg_id) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "UPDATE messages SET delivery_state = 'failed' "
      "WHERE client_msg_id = ? AND delivery_state = 'pending'");
  stmt.bind(1, client_msg_id);
  stmt.exec();
}

void LocalStore::markPendingAck(const std::string& client_msg_id,
                                const std::string& message_id,
                                int64_t seq) {
  if (client_msg_id.empty() || message_id.empty() || seq <= 0) return;
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "UPDATE messages SET message_id = ?, seq = ?, delivery_state = 'sent' "
      "WHERE client_msg_id = ?");
  stmt.bind(1, message_id);
  stmt.bind(2, seq);
  stmt.bind(3, client_msg_id);
  stmt.exec();
  SQLite::Statement del(*db_, "DELETE FROM outbox WHERE client_msg_id = ?");
  del.bind(1, client_msg_id);
  del.exec();
}

void LocalStore::enqueueOutbox(const OutboxItem& item) {
  if (item.client_msg_id.empty() || item.conversation_id.empty()) return;
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "INSERT INTO outbox "
      "(client_msg_id, conversation_id, type, content, metadata_json, "
      " attempts, next_retry_at, last_error, created_at) "
      "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) "
      "ON CONFLICT (client_msg_id) DO UPDATE SET "
      "conversation_id = excluded.conversation_id, "
      "type = excluded.type, "
      "content = excluded.content, "
      "metadata_json = excluded.metadata_json, "
      "attempts = excluded.attempts, "
      "next_retry_at = excluded.next_retry_at, "
      "last_error = excluded.last_error");
  stmt.bind(1, item.client_msg_id);
  stmt.bind(2, item.conversation_id);
  stmt.bind(3, item.type);
  stmt.bind(4, item.content);
  stmt.bind(5, item.metadata_json);
  stmt.bind(6, item.attempts);
  stmt.bind(7, item.next_retry_at);
  stmt.bind(8, item.last_error);
  stmt.bind(9, item.created_at);
  stmt.exec();
}

void LocalStore::removeOutbox(const std::string& client_msg_id) {
  if (client_msg_id.empty()) return;
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(*db_, "DELETE FROM outbox WHERE client_msg_id = ?");
  stmt.bind(1, client_msg_id);
  stmt.exec();
}

void LocalStore::markOutboxRetry(const std::string& client_msg_id,
                                 int attempts,
                                 int64_t next_retry_at,
                                 const std::string& last_error) {
  if (client_msg_id.empty()) return;
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "UPDATE outbox SET attempts = ?, next_retry_at = ?, last_error = ? "
      "WHERE client_msg_id = ?");
  stmt.bind(1, attempts);
  stmt.bind(2, next_retry_at);
  stmt.bind(3, last_error);
  stmt.bind(4, client_msg_id);
  stmt.exec();
}

std::vector<OutboxItem> LocalStore::listDueOutbox(int64_t now_ms, int limit) {
  std::lock_guard<std::mutex> lk(db_mu_);
  std::vector<OutboxItem> out;
  SQLite::Statement stmt(
      *db_,
      "SELECT client_msg_id, conversation_id, type, content, metadata_json, "
      "       attempts, next_retry_at, last_error, created_at "
      "FROM outbox "
      "WHERE next_retry_at <= ? "
      "ORDER BY created_at ASC "
      "LIMIT ?");
  stmt.bind(1, now_ms);
  stmt.bind(2, limit);
  while (stmt.executeStep()) {
    OutboxItem item;
    item.client_msg_id = stmt.getColumn(0).getString();
    item.conversation_id = stmt.getColumn(1).getString();
    item.type = stmt.getColumn(2).getString();
    item.content = stmt.getColumn(3).getString();
    item.metadata_json = stmt.getColumn(4).getString();
    item.attempts = stmt.getColumn(5).getInt();
    item.next_retry_at = stmt.getColumn(6).getInt64();
    item.last_error = stmt.getColumn(7).getString();
    item.created_at = stmt.getColumn(8).getInt64();
    out.push_back(std::move(item));
  }
  return out;
}

std::optional<int64_t> LocalStore::nextOutboxRetryAt() {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(*db_, "SELECT MIN(next_retry_at) FROM outbox");
  if (stmt.executeStep() && !stmt.getColumn(0).isNull()) {
    return stmt.getColumn(0).getInt64();
  }
  return std::nullopt;
}

void LocalStore::resetOutboxBackoff() {
  std::lock_guard<std::mutex> lk(db_mu_);
  db_->exec("UPDATE outbox SET next_retry_at = 0;");
}

bool LocalStore::deleteLocalFailedMessage(const std::string& client_msg_id) {
  if (client_msg_id.empty()) return false;
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Transaction tx(*db_);
  SQLite::Statement del_outbox(*db_, "DELETE FROM outbox WHERE client_msg_id = ?");
  del_outbox.bind(1, client_msg_id);
  del_outbox.exec();
  SQLite::Statement del_msg(
      *db_,
      "DELETE FROM messages WHERE client_msg_id = ? AND seq = 0 AND delivery_state != 'sent'");
  del_msg.bind(1, client_msg_id);
  const int removed = del_msg.exec();
  tx.commit();
  return removed > 0;
}

bool LocalStore::markMessagePending(const std::string& client_msg_id) {
  if (client_msg_id.empty()) return false;
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "UPDATE messages SET delivery_state = 'pending' "
      "WHERE client_msg_id = ? AND seq = 0 AND delivery_state = 'failed'");
  stmt.bind(1, client_msg_id);
  return stmt.exec() > 0;
}

std::vector<LocalMessage> LocalStore::listMessages(
    const std::string& conversation_id,
    int64_t since_seq,
    int limit, bool contiguous) {
  std::lock_guard<std::mutex> lk(db_mu_);
  std::vector<LocalMessage> out;
  SQLite::Statement stmt(
      *db_,
      "SELECT client_msg_id, message_id, conversation_id, seq, sender_id, "
      "       sender_type, type, content, metadata_json, created_at, delivery_state "
      "FROM messages "
      "WHERE conversation_id = ? AND (seq > ? OR seq = 0) "
      "ORDER BY (seq = 0) DESC, seq DESC, created_at DESC "
      "LIMIT ?");
  stmt.bind(1, conversation_id);
  stmt.bind(2, since_seq);
  stmt.bind(3, limit);

  while (stmt.executeStep()) {
    LocalMessage m;
    m.client_msg_id = stmt.getColumn(0).getString();
    m.message_id = stmt.getColumn(1).getString();
    m.conversation_id = stmt.getColumn(2).getString();
    m.seq = stmt.getColumn(3).getInt64();
    // Do not display isolated old cache entries across an unloaded page.
    if (contiguous && !out.empty() && out.back().seq > 0 && m.seq + 1 != out.back().seq) break;
    m.sender_id = stmt.getColumn(4).getString();
    m.sender_type = stmt.getColumn(5).getString();
    m.type = stmt.getColumn(6).getString();
    m.content = stmt.getColumn(7).getString();
    m.metadata_json = stmt.getColumn(8).getString();
    m.created_at = stmt.getColumn(9).getInt64();
    m.delivery_state = stmt.getColumn(10).getString();
    out.push_back(std::move(m));
  }
  std::reverse(out.begin(), out.end());
  return out;
}

ChatCache LocalStore::chatCache(const std::string& cid, int page_size) {
  std::lock_guard<std::mutex> lk(db_mu_);
  ChatCache cache;
  SQLite::Statement chat(*db_, "SELECT payload_json FROM conversations WHERE conversation_id=?");
  chat.bind(1, cid);
  if (chat.executeStep()) {
    const auto row = nlohmann::json::parse(chat.getColumn(0).getString());
    cache.latest = jsonInt64(row, "latest_seq", -1);
    cache.read = jsonInt64(row, "last_read_seq");
  }

  // An inbox frame can be ahead of history. Trust a run only when it covers
  // a full visible page or reaches message 1. Ignore pending/failed sends.
  SQLite::Statement rows(*db_, "SELECT seq FROM messages WHERE conversation_id=? AND seq>0 "
                               "ORDER BY seq DESC LIMIT ?");
  rows.bind(1, cid);
  rows.bind(2, page_size * 2);
  int count = 0;
  int64_t head = 0;
  while (rows.executeStep()) {
    const auto seq = rows.getColumn(0).getInt64();
    if (!count || seq != head - count) {
      head = seq;
      count = 0;
    }
    if (++count >= page_size || seq == 1) {
      cache.cursor = head;
      break;
    }
  }
  return cache;
}

int64_t LocalStore::latestSeq(const std::string& conversation_id) {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Statement stmt(
      *db_,
      "SELECT COALESCE(MAX(seq), 0) FROM messages WHERE conversation_id = ?");
  stmt.bind(1, conversation_id);
  if (stmt.executeStep()) {
    return stmt.getColumn(0).getInt64();
  }
  return 0;
}

void LocalStore::clearSessionTokens() {
  std::lock_guard<std::mutex> lk(db_mu_);
  db_->exec("DELETE FROM kv_meta WHERE key IN ('access_token','refresh_token','token_expires_at');");
}

void LocalStore::clearUserData() {
  std::lock_guard<std::mutex> lk(db_mu_);
  SQLite::Transaction tx(*db_);
  db_->exec("DELETE FROM conversations;");
  db_->exec("DELETE FROM messages;");
  db_->exec("DELETE FROM outbox;");
  db_->exec("DELETE FROM kv_meta WHERE key != 'device_id';");
  tx.commit();
}

}  // namespace stratchat
