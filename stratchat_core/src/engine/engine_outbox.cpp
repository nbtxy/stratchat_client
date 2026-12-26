#include "engine/engine.hpp"

#include <algorithm>
#include <chrono>

#include "engine/engine_internal.hpp"
#include "util/json_safe.hpp"

namespace stratchat {

namespace {

bool isRetryableSendFailure(const HttpResponse& res) {
  return res.status == 0 || res.status == 408 || res.status == 429 || res.status >= 500;
}

int64_t outboxBackoffMs(int attempts) {
  const int shift = std::min(4, std::max(0, attempts - 1));
  return 2000LL << shift;  // 2s, 4s, 8s, 16s, 32s
}

}  // namespace

void CoreEngine::wakeOutboxTimer() {
  outbox_cv_.notify_one();
}

void CoreEngine::runOutboxTimer() {
  std::unique_lock<std::mutex> lk(outbox_mu_);
  while (!outbox_stop_) {
    const auto next_at = store_->nextOutboxRetryAt();
    if (!next_at) {
      outbox_cv_.wait(lk, [this]() { return outbox_stop_ || store_->nextOutboxRetryAt().has_value(); });
      continue;
    }
    const auto now = nowMs();
    if (*next_at <= now) {
      lk.unlock();
      if (alive_->load()) {
        executor_.post([this]() {
          if (started_) scheduleOutboxFlush(false);
        });
      }
      lk.lock();
      // Avoid tight spin while flushOutboxNetwork runs asynchronously.
      outbox_cv_.wait_for(lk, std::chrono::milliseconds(500), [this]() { return outbox_stop_; });
      continue;
    }
    const auto wait_ms = std::min<int64_t>(*next_at - now, 60'000);
    outbox_cv_.wait_for(lk, std::chrono::milliseconds(wait_ms), [this]() { return outbox_stop_; });
  }
}

void CoreEngine::scheduleOutboxFlush(bool reset_backoff) {
  if (!started_) return;
  if (reset_backoff) store_->resetOutboxBackoff();
  const auto generation = session_generation_.load();
  outbox_executor_.post([this, generation]() {
    flushOutboxNetwork(generation);
  });
}

void CoreEngine::flushOutboxNetwork(uint64_t generation) {
  if (!alive_->load() || generation != session_generation_.load()) return;
  const auto due = store_->listDueOutbox(nowMs(), 20);
  if (due.empty()) return;
  for (const auto& item : due) {
    if (!alive_->load() || generation != session_generation_.load()) return;
    if (store_->markMessagePending(item.client_msg_id)) {
      executor_.post([this, generation]() {
        if (generation == session_generation_.load()) emitSnapshot();
      });
    }
    deliverOutboxItem(generation, item);
  }
  wakeOutboxTimer();
}

void CoreEngine::deliverOutboxItem(uint64_t generation,
                                   const OutboxItem& item,
                                   const std::string& req_id) {
  if (generation != session_generation_.load()) return;
  // Claim a short in-flight lease so the retry timer won't re-queue while HTTP is running.
  store_->markOutboxRetry(item.client_msg_id, item.attempts, nowMs() + 30'000, item.last_error);
  nlohmann::json body = {{"client_msg_id", item.client_msg_id},
                         {"type", item.type},
                         {"content", item.content}};
  if (!item.metadata_json.empty()) body["metadata_json"] = item.metadata_json;

  HttpResponse res;
  int64_t seq = 0;
  std::string msg_id;
  int64_t created_at = item.created_at;
  bool confirmed = false;
  try {
    std::string access;
    {
      std::lock_guard<std::mutex> lk(state_mu_);
      access = access_token_;
    }
    // A cached Apple session can be usable offline before its first token refresh.
    if (!access.empty() || tryRefreshAccessToken(generation)) {
      res = authedRequest(
          generation, "POST", "/api/v1/conversations/" + item.conversation_id + "/messages", &body);
    } else {
      res.error = "network_error";
    }
    if (generation != session_generation_.load()) return;
    if (res.ok()) {
      const auto message = jsonObj(res.body, "message");
      msg_id = jsonStr(message, "message_id");
      seq = jsonInt64(message, "seq");
      if (!msg_id.empty() && seq > 0 &&
          jsonStr(message, "client_msg_id") == item.client_msg_id) {
        created_at = jsonInt64(message, "created_at", item.created_at);
        confirmed = true;
      }
    }
  } catch (...) {
    store_->markOutboxRetry(item.client_msg_id, item.attempts + 1,
                            nowMs() + outboxBackoffMs(item.attempts + 1), "network_error");
    wakeOutboxTimer();
    executor_.post([this, generation, client_msg_id = item.client_msg_id]() {
      if (generation != session_generation_.load()) return;
      store_->markPendingFailed(client_msg_id);
      emitSnapshot();
    });
    throw;
  }

  if (confirmed) {
    store_->removeOutbox(item.client_msg_id);
  } else {
    const int next_attempts = item.attempts + 1;
    const std::string err =
        res.ok() ? "operation_failed" : extractHttpError(res);
    if (isRetryableSendFailure(res) && next_attempts < max_outbox_attempts_) {
      store_->markOutboxRetry(item.client_msg_id, next_attempts,
                              nowMs() + outboxBackoffMs(next_attempts), err);
      wakeOutboxTimer();
    } else {
      store_->removeOutbox(item.client_msg_id);
    }
  }

  executor_.post([this, req_id, generation, item, res, msg_id, seq,
                  created_at, confirmed]() {
    if (generation != session_generation_.load()) return;
    if (confirmed) {
      store_->markPendingAck(item.client_msg_id, msg_id, seq);
      LocalMessage acked;
      acked.client_msg_id = item.client_msg_id;
      acked.message_id = msg_id;
      acked.conversation_id = item.conversation_id;
      acked.seq = seq;
      acked.sender_id = jsonStr(current_user_, "user_id");
      acked.sender_type = "user";
      acked.type = item.type;
      acked.content = item.content;
      acked.metadata_json = item.metadata_json;
      acked.created_at = created_at;
      acked.delivery_state = "sent";
      store_->applyMessage(acked, acked.sender_id);
    } else {
      store_->markPendingFailed(item.client_msg_id);
    }
    // Publish delivery before any additional network round trips.
    emitSnapshot();
    if (!req_id.empty()) {
      emitCommandResult(req_id, confirmed, res.body,
                        !confirmed && res.ok() ? "operation_failed" : extractHttpError(res));
    }
    if (confirmed) {
      markRead(item.conversation_id, seq);
      if (item.conversation_id == active_conversation_id_ && seq == synced_seq_ + 1) {
        synced_seq_ = seq;
      }
    }
  });
}



}  // namespace stratchat
