#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#include <thread>
#include <atomic>
#include <catch2/catch_test_macros.hpp>
#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <mutex>
#include <nlohmann/json.hpp>
#include <random>
#include <string>
#include <vector>

#include "engine/engine.hpp"
#include "storage/local_store.hpp"
#include "stratchat/stratchat.h"


TEST_CASE("LocalStore persists metadata, conversations, and ordered messages") {
  const auto tmp_dir =
      std::filesystem::temp_directory_path() / "stratchat_core_test_store";
  std::filesystem::remove_all(tmp_dir);

  stratchat::LocalStore store((tmp_dir / "test.db").string());

  store.setMeta("device_id", "dev_test_1");
  REQUIRE(store.getMeta("device_id").value_or("") == "dev_test_1");

  stratchat::LocalMessage m1;
  m1.client_msg_id = "cmsg_1";
  m1.message_id = "cmsg_1";
  m1.conversation_id = "cnv_1";
  m1.seq = 0;
  m1.sender_id = "usr_alice";
  m1.content = "Hello offline!";
  m1.created_at = 1000;
  m1.delivery_state = "pending";
  store.upsertMessage(m1);

  auto before_ack = store.listMessages("cnv_1", 0, 20);
  REQUIRE(before_ack.size() == 1);
  REQUIRE(before_ack[0].delivery_state == "pending");

  store.markPendingAck("cmsg_1", "msg_server_1", 7);
  REQUIRE(store.latestSeq("cnv_1") == 7);

  auto after_ack = store.listMessages("cnv_1", 0, 20);
  REQUIRE(after_ack.size() == 1);
  REQUIRE(after_ack[0].message_id == "msg_server_1");
  REQUIRE(after_ack[0].seq == 7);
  REQUIRE(after_ack[0].delivery_state == "sent");

  std::filesystem::remove_all(tmp_dir);
}

TEST_CASE("C11 ABI creates engine, emits snapshot, and handles commands") {
  const auto tmp_dir =
      std::filesystem::temp_directory_path() / "stratchat_core_test_abi";
  std::filesystem::remove_all(tmp_dir);

  struct Capture {
    std::mutex mu;
    std::condition_variable cv;
    std::vector<nlohmann::json> events;
  } cap;

  auto cb = [](char* owned_json, void* userdata) {
    auto* c = static_cast<Capture*>(userdata);
    auto parsed = nlohmann::json::parse(owned_json, nullptr, false);
    stratchat_free_string(owned_json);
    if (!parsed.is_discarded()) {
      std::lock_guard<std::mutex> lk(c->mu);
      c->events.push_back(std::move(parsed));
    }
    c->cv.notify_all();
  };

  nlohmann::json cfg = {{"data_dir", tmp_dir.string()},
                        {"api_base_url", "http://127.0.0.1:1"},
                        {"platform", "macos"},
                        {"device_name", "Test Mac"}};

  StratChatEngine* engine =
      stratchat_create_owned(cfg.dump().c_str(), cb, &cap);
  REQUIRE(engine != nullptr);

  char* snap_raw = stratchat_get_snapshot(engine);
  REQUIRE(snap_raw != nullptr);
  auto snap = nlohmann::json::parse(snap_raw);
  stratchat_free_string(snap_raw);

  REQUIRE(snap["authenticated"] == false);
  REQUIRE(snap["platform"] == "macos");
  REQUIRE(!snap["device_id"].get<std::string>().empty());

  // Dispatch an unknown command and verify structured error callback
  stratchat_dispatch(engine, R"({"id":"req_1","type":"unknown_test_cmd"})");
  // Dispatch an HTTP command to an unreachable port: must return clean error, never throw/crash!
  stratchat_dispatch(engine, R"({"id":"req_net_fail","type":"auth_send_otp","email":"a@b.com"})");
  {
    std::unique_lock<std::mutex> lk(cap.mu);
    bool got = cap.cv.wait_for(lk, std::chrono::seconds(5), [&]() {
      bool seen_unknown = false;
      bool seen_net_fail = false;
      for (const auto& e : cap.events) {
        if (e.value("type", "") == "command_result") {
          const auto id = e["payload"].value("id", "");
          if (id == "req_1") seen_unknown = true;
          if (id == "req_net_fail" && e["payload"].value("ok", true) == false) {
            seen_net_fail = true;
          }
        }
      }
      return seen_unknown && seen_net_fail;
    });
    REQUIRE(got);
  }

  stratchat_destroy(engine);
  std::filesystem::remove_all(tmp_dir);
}


TEST_CASE("LocalStore is thread-safe under concurrent message upserts and reads") {
  auto tmp_dir = std::filesystem::temp_directory_path() / "stratchat_core_test_mt";
  std::filesystem::remove_all(tmp_dir);
  std::filesystem::create_directories(tmp_dir);

  stratchat::LocalStore store((tmp_dir / "mt.db").string());
  std::atomic<bool> done{false};

  std::thread writer([&]() {
    for (int i = 1; i <= 100; ++i) {
      stratchat::LocalMessage m;
      m.seq = i;
      m.message_id = "msg_" + std::to_string(i);
      m.client_msg_id = "cmsg_" + std::to_string(i);
      m.conversation_id = "cnv_mt";
      m.sender_id = "usr_1";
      m.content = "hello " + std::to_string(i);
      m.created_at = 1700000000000LL + i;
      store.upsertMessage(m);
    }
    done.store(true);
  });

  while (!done.load()) {
    auto msgs = store.listMessages("cnv_mt", 0, 200);
    REQUIRE(msgs.size() <= 100);
  }
  writer.join();

  auto final_msgs = store.listMessages("cnv_mt", 0, 200);
  REQUIRE(final_msgs.size() == 100);
  std::filesystem::remove_all(tmp_dir);
}


TEST_CASE("Conversation tail keeps newest messages, pending sends and in-place message updates") {
  stratchat::LocalStore store(":memory:");
  stratchat::LocalMessage msg;
  msg.conversation_id = "cnv_tail";
  for (int i = 1; i <= 230; ++i) {
    msg.seq = i;
    msg.message_id = msg.client_msg_id = "id" + std::to_string(i);
    store.upsertMessage(msg);
  }
  msg.type = "text";
  msg.content = "completed";
  store.upsertMessage(msg);
  msg.client_msg_id = "new";
  msg.seq = 0;
  msg.delivery_state = "pending";
  store.upsertMessage(msg);
  auto tail = store.listMessages("cnv_tail", 0, 200);
  REQUIRE(tail.size() == 200);
  REQUIRE(tail.front().seq == 32);
  REQUIRE(tail[198].content == "completed");
  REQUIRE(tail.back().delivery_state == "pending");
  store.upsertConversationsJson(nlohmann::json::array({{{"conversation_id", "cnv_tail"}}}));
  store.upsertConversationsJson(nlohmann::json::array());
  REQUIRE(store.listConversationsJson().empty());
}

TEST_CASE("External credential store migration keeps device and user metadata only") {
  const auto dir = std::filesystem::temp_directory_path() / "stratchat_test_session_migration";
  stratchat::LocalStore store((dir / "test.db").string());
  store.setMeta("device_id", "test-device");
  store.setMeta("access_token", "test-access");
  store.setMeta("refresh_token", "test-refresh");
  store.setMeta("token_expires_at", "100");
  store.setMeta("current_user", "test-user");
  store.clearSessionTokens();
  REQUIRE_FALSE(store.getMeta("access_token"));
  REQUIRE_FALSE(store.getMeta("refresh_token"));
  REQUIRE_FALSE(store.getMeta("token_expires_at"));
  REQUIRE(store.getMeta("current_user").value() == "test-user");
  REQUIRE(store.getMeta("device_id").value() == "test-device");
}

TEST_CASE("Offline send with a cached Apple session never remains pending") {
  const auto dir = std::filesystem::temp_directory_path() /
                   ("stratchat_offline_send_" + std::to_string(std::random_device{}()));
  REQUIRE(std::filesystem::create_directory(dir));
  {
    stratchat::LocalStore store((dir / "stratchat-im.db").string());
    store.setMeta("current_user", R"({"user_id":"u1"})");
  }
  stratchat::EngineConfig config;
  config.data_dir = dir.string();
  config.api_base_url = "http://127.0.0.1:1";
  config.external_token_storage = true;
  config.saved_refresh_token = "offline-test";
  std::vector<nlohmann::json> events;
  {
    stratchat::CoreEngine engine(config, [&](const std::string& raw) {
      events.push_back(nlohmann::json::parse(raw));
    });
    engine.start();
    engine.dispatch(R"({"type":"open_conversation","conversation_id":"c1"})");
    engine.dispatch(R"({"type":"send_message","id":"s1","client_msg_id":"local1","content":"hello"})");
    // Destruction drains the serial executor, including the HTTP failure.
  }
  std::string state;
  bool failed = false;
  for (const auto& event : events) {
    const auto& payload = event.at("payload");
    if (event.at("type") == "snapshot" && !payload.at("active_messages").empty()) {
      REQUIRE(payload.at("active_messages").size() == 1);
      state = payload.at("active_messages").front().at("delivery_state");
    }
    if (event.at("type") == "command_result" && payload.at("id") == "s1") {
      failed = !payload.at("ok").get<bool>();
    }
  }
  REQUIRE(failed);
  REQUIRE(state == "failed");
  std::filesystem::remove_all(dir);
}

TEST_CASE("Late acknowledgements reconcile retries without duplicates or resurrecting cleared rows") {
  stratchat::LocalStore store(":memory:");
  stratchat::LocalMessage message;
  message.conversation_id = "chat";
  message.message_id = message.client_msg_id = "local";
  message.delivery_state = "pending";
  store.upsertMessage(message);
  store.markPendingFailed("local");
  REQUIRE(store.listMessages("chat").at(0).delivery_state == "failed");
  store.upsertMessage(message);
  REQUIRE(store.listMessages("chat").at(0).delivery_state == "pending");
  store.markPendingFailed("local");
  store.markPendingAck("local", "server", 42);
  store.markPendingFailed("local");
  store.upsertMessage(message);
  const auto rows = store.listMessages("chat");
  REQUIRE(rows.size() == 1);
  REQUIRE(rows.front().delivery_state == "sent");
  REQUIRE(rows.front().message_id == "server");
  REQUIRE(rows.front().seq == 42);
  store.clearUserData();
  store.markPendingFailed("local");
  REQUIRE(store.listMessages("chat").empty());
}

TEST_CASE("An interrupted send becomes retryable on restart and reconciles with history") {
  const auto dir = std::filesystem::temp_directory_path() /
                   ("stratchat_interrupted_send_" + std::to_string(std::random_device{}()));
  REQUIRE(std::filesystem::create_directory(dir));
  stratchat::LocalMessage message;
  message.conversation_id = "chat";
  message.message_id = message.client_msg_id = "local";
  message.delivery_state = "pending";
  {
    stratchat::LocalStore store((dir / "test.db").string());
    store.upsertMessage(message);
  }
  {
    stratchat::LocalStore store((dir / "test.db").string());
    REQUIRE(store.listMessages("chat").at(0).delivery_state == "failed");
    message.message_id = "server";
    message.seq = 2;
    message.delivery_state = "sent";
    store.upsertMessage(message);
    const auto rows = store.listMessages("chat");
    REQUIRE(rows.size() == 1);
    REQUIRE(rows.front().delivery_state == "sent");
  }
  std::filesystem::remove_all(dir);
}

TEST_CASE("Inbox deltas reorder, unhide and advance reads without double counting") {
  stratchat::LocalStore store(":memory:");
  store.upsertConversationsJson(nlohmann::json::array({
    {{"conversation_id", "a"}, {"latest_seq", 5}, {"is_hidden", true}, {"last_read_seq", 1}, {"updated_at", 1}},
    {{"conversation_id", "b"}, {"updated_at", 2}}
  }));
  stratchat::LocalMessage msg;
  msg.conversation_id = "a";
  msg.sender_id = "peer";
  msg.seq = 6;
  msg.created_at = 3;
  msg.content = "早上好";
  REQUIRE(store.applyMessage(msg, "me"));
  REQUIRE(store.applyMessage(msg, "me"));
  msg.seq = 4;
  msg.content = "old";
  REQUIRE(store.applyMessage(msg, "me"));
  auto row = store.listConversationsJson().at(0);
  REQUIRE(row.at("conversation_id") == "a");
  REQUIRE(row.at("last_preview") == "早上好");
  REQUIRE(row.at("is_hidden") == false);
  REQUIRE(row.at("unread_count") == 1);
  REQUIRE(store.applyRead("a", 6));
  REQUIRE_FALSE(store.applyRead("a", 3));
  REQUIRE(store.listConversationsJson().at(0).at("unread_count") == 0);
  msg.sender_id = "me";
  msg.seq = 8;
  REQUIRE(store.applyMessage(msg, "me"));
  REQUIRE(store.listConversationsJson().at(0).at("unread_count") == 0);
  msg.conversation_id = "unknown";
  REQUIRE_FALSE(store.applyMessage(msg, "me"));
}

TEST_CASE("Paged chat snapshots stop at gaps and include pending sends") {
  stratchat::LocalStore store(":memory:");
  auto add = [&](int seq) {
    stratchat::LocalMessage msg;
    msg.conversation_id = "a";
    msg.client_msg_id = msg.message_id = std::to_string(seq);
    msg.seq = seq;
    store.upsertMessage(msg);
  };
  for (int i = 1; i <= 101; ++i) if (i != 51) add(i);
  add(0);
  auto page = store.listMessages("a", 0, 100, true);
  REQUIRE(page.size() == 51);
  REQUIRE(page.front().seq == 52);
  REQUIRE(page.back().seq == 0);
  add(51);
  REQUIRE(store.listMessages("a", 0, 100, true).front().seq == 3);
}

TEST_CASE("Network counters separate failed and successful attempts") {
  stratchat::NetworkStats stats;
  REQUIRE(stats.snapshot().at("success_rate").is_null());
  stats.record(stratchat::NetworkStats::Clock::now() - std::chrono::milliseconds(20), false);
  stats.record(stratchat::NetworkStats::Clock::now(), true);
  const auto value = stats.snapshot();
  REQUIRE(value.at("attempts") == 2);
  REQUIRE(value.at("success_rate") == 0.5);
  REQUIRE(value.at("total_ms").get<int>() >= 20);
}

TEST_CASE("Opening a chat resumes at a verified SQLite cursor across restarts") {
  const auto dir = std::filesystem::temp_directory_path() /
                   ("stratchat_resume_" + std::to_string(std::random_device{}()));
  const auto path = (dir / "cache.db").string();
  auto add = [](stratchat::LocalStore& store, int seq) {
    stratchat::LocalMessage m;
    m.conversation_id = "a";
    m.seq = seq;
    m.client_msg_id = m.message_id = std::to_string(seq);
    store.upsertMessage(m);
  };
  {
    stratchat::LocalStore store(path);
    store.upsertConversationsJson(nlohmann::json::array({
        {{"conversation_id", "a"}, {"latest_seq", 105}, {"last_read_seq", 100}}}));
    REQUIRE(store.chatCache("a", 50).cursor == 0);
    for (int n = 56; n <= 105; ++n) add(store, n);
    add(store, 0);
    add(store, 108);
  }
  {
    stratchat::LocalStore store(path);
    const auto cached = store.chatCache("a", 50);
    REQUIRE(cached.latest == 105);
    REQUIRE(cached.read == 100);
    REQUIRE(cached.cursor == 105);
    add(store, 106);
    add(store, 107);
    REQUIRE(store.chatCache("a", 50).cursor == 108);
    REQUIRE(store.chatCache("unknown", 50).latest == -1);
    store.clearUserData();
    REQUIRE(store.chatCache("a", 50).cursor == 0);
    add(store, 1);
    add(store, 3);
    REQUIRE(store.chatCache("a", 50).cursor == 1);
  }
  std::filesystem::remove_all(dir);
}

TEST_CASE("Local first page is available while the command executor is blocked") {
  const auto dir = std::filesystem::temp_directory_path() /
                   ("stratchat_cold_" + std::to_string(std::random_device{}()));
  {
    stratchat::LocalStore db((dir / "stratchat-im.db").string());
    db.setMeta("current_user", R"({"user_id":"alice"})");
    stratchat::LocalMessage msg;
    msg.conversation_id = "chat";
    for (int i = 1; i <= 80; ++i) {
      msg.seq = i;
      msg.client_msg_id = msg.message_id = std::to_string(i);
      db.upsertMessage(msg);
    }
  }
  struct Gate {
    std::mutex mutex;
    std::condition_variable cv;
    bool entered = false, released = false, timed_out = false;
  } gate;
  auto callback = [](const char*, void* context) {
    auto& g = *static_cast<Gate*>(context);
    std::unique_lock lock(g.mutex);
    g.entered = true;
    g.cv.notify_all();
    if (!g.cv.wait_for(lock, std::chrono::seconds(4), [&] { return g.released; }))
      g.timed_out = true;
  };
  const auto config = nlohmann::json{{"data_dir", dir.string()}, {"external_token_storage", true},
                                     {"saved_refresh_token", "offline"}}.dump();
  auto engine = stratchat_create(config.c_str(), callback, &gate);
  REQUIRE(engine);
  stratchat_dispatch(engine, R"({"id":"block","type":"unknown"})");
  bool busy;
  {
    std::unique_lock lock(gate.mutex);
    busy = gate.cv.wait_for(lock, std::chrono::seconds(2), [&] { return gate.entered; });
  }
  auto read = [&](const char* origin, const char* user, const char* chat) {
    char* raw = stratchat_get_cached_messages(engine, origin, user, chat);
    auto result = nlohmann::json::parse(raw ? raw : "null", nullptr, false);
    stratchat_free_string(raw);
    return result;
  };
  const auto page = read("https://stratchat.app", "alice", "chat");
  const auto other = read("https://stratchat.app", "bob", "chat");
  const auto server = read("https://other.example", "alice", "chat");
  const auto empty = read("https://stratchat.app", "alice", "other");
  char* raw = stratchat_get_snapshot(engine);
  auto snapshot = nlohmann::json::parse(raw, nullptr, false);
  stratchat_free_string(raw);
  {
    std::lock_guard lock(gate.mutex);
    gate.released = true;
  }
  gate.cv.notify_all();
  stratchat_destroy(engine);
  std::filesystem::remove_all(dir);
  REQUIRE(busy);
  REQUIRE_FALSE(gate.timed_out);
  REQUIRE(page.size() == 50);
  REQUIRE(page.front()["seq"] == 31);
  REQUIRE(page.back()["seq"] == 80);
  REQUIRE(other.empty());
  REQUIRE(server.empty());
  REQUIRE(empty.empty());
  REQUIRE(snapshot["active_conversation_id"] == "");
}

TEST_CASE("Opening a chat and paging cached history are not blocked by slow startup sync") {
  const auto dir = std::filesystem::temp_directory_path() /
                   ("stratchat_split_exec_" + std::to_string(std::random_device{}()));
  {
    stratchat::LocalStore db((dir / "stratchat-im.db").string());
    db.setMeta("current_user", R"({"user_id":"alice"})");
    db.upsertConversationsJson(nlohmann::json::array({
        {{"conversation_id", "chat"}, {"latest_seq", 120}, {"last_read_seq", 120}, {"updated_at", 120}}}));
    stratchat::LocalMessage msg;
    msg.conversation_id = "chat";
    for (int i = 1; i <= 120; ++i) {
      msg.seq = i;
      msg.client_msg_id = msg.message_id = std::to_string(i);
      msg.content = "msg " + std::to_string(i);
      msg.created_at = i;
      db.upsertMessage(msg);
    }
  }

  // Local TCP server that accepts the startup refresh connection and holds it open
  // until the local open_conversation and older_messages commands have completed.
  int listen_fd = ::socket(AF_INET, SOCK_STREAM, 0);
  REQUIRE(listen_fd >= 0);
  int opt = 1;
  ::setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));
  sockaddr_in addr{};
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  addr.sin_port = 0;
  REQUIRE(::bind(listen_fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) == 0);
  REQUIRE(::listen(listen_fd, 4) == 0);
  socklen_t len = sizeof(addr);
  REQUIRE(::getsockname(listen_fd, reinterpret_cast<sockaddr*>(&addr), &len) == 0);
  const uint16_t port = ntohs(addr.sin_port);

  std::mutex srv_mu;
  std::condition_variable srv_cv;
  bool accepted = false;
  bool release_server = false;
  std::thread server_thread([&]() {
    int client_fd = ::accept(listen_fd, nullptr, nullptr);
    {
      std::lock_guard<std::mutex> lk(srv_mu);
      accepted = true;
    }
    srv_cv.notify_all();
    {
      std::unique_lock<std::mutex> lk(srv_mu);
      srv_cv.wait_for(lk, std::chrono::seconds(5), [&]() { return release_server; });
    }
    if (client_fd >= 0) ::close(client_fd);
    ::close(listen_fd);
  });

  struct Capture {
    std::mutex mu;
    std::condition_variable cv;
    size_t opened_count = 0;
    size_t paged_count = 0;
  } cap;

  stratchat::EngineConfig config;
  config.data_dir = dir.string();
  config.api_base_url = "http://127.0.0.1:" + std::to_string(port);
  config.external_token_storage = true;
  config.saved_refresh_token = "slow-refresh-token";

  auto cleanup = [&]() {
    {
      std::lock_guard<std::mutex> lk(srv_mu);
      release_server = true;
    }
    srv_cv.notify_all();
    ::shutdown(listen_fd, SHUT_RDWR);
    ::close(listen_fd);
    if (server_thread.joinable()) server_thread.join();
  };

  {
    stratchat::CoreEngine engine(config, [&](const std::string& raw) {
      auto evt = nlohmann::json::parse(raw, nullptr, false);
      if (evt.is_discarded() || evt.value("type", "") != "snapshot") return;
      const auto& payload = evt["payload"];
      if (payload.value("active_conversation_id", "") != "chat") return;
      const auto count = payload["active_messages"].size();
      {
        std::lock_guard<std::mutex> lk(cap.mu);
        if (count == 50) cap.opened_count = count;
        if (count == 100) cap.paged_count = count;
      }
      cap.cv.notify_all();
    });

    engine.start();
    bool got_accept = false;
    {
      std::unique_lock<std::mutex> lk(srv_mu);
      got_accept = srv_cv.wait_for(lk, std::chrono::seconds(3), [&]() { return accepted; });
    }
    if (!got_accept) {
      cleanup();
      FAIL("Startup refresh did not connect to local test server");
    }

    // Startup HTTP refresh is currently blocked inside sync_executor_.
    // Local open_conversation and cached older_messages must still complete immediately.
    engine.dispatch(R"({"id":"open1","type":"open_conversation","conversation_id":"chat"})");
    engine.dispatch(R"({"id":"older1","type":"older_messages"})");

    bool fast = false;
    {
      std::unique_lock<std::mutex> lk(cap.mu);
      fast = cap.cv.wait_for(lk, std::chrono::milliseconds(500), [&]() {
        return cap.opened_count == 50 && cap.paged_count == 100;
      });
    }

    cleanup();
    REQUIRE(fast);
  }

  std::filesystem::remove_all(dir);
}

TEST_CASE("LocalStore outbox persists retries, orders FIFO, and deletes only failed sends") {
  stratchat::LocalStore store(":memory:");
  stratchat::LocalMessage sent;
  sent.client_msg_id = "c_sent";
  sent.message_id = "m_1";
  sent.conversation_id = "c1";
  sent.seq = 1;
  sent.content = "delivered";
  sent.delivery_state = "sent";
  store.upsertMessage(sent);

  stratchat::LocalMessage failed;
  failed.client_msg_id = "c_fail";
  failed.message_id = "c_fail";
  failed.conversation_id = "c1";
  failed.seq = 0;
  failed.content = "offline";
  failed.delivery_state = "failed";
  store.upsertMessage(failed);

  stratchat::OutboxItem o1;
  o1.client_msg_id = "c_fail";
  o1.conversation_id = "c1";
  o1.content = "offline";
  o1.next_retry_at = 2000;
  o1.created_at = 100;
  store.enqueueOutbox(o1);

  stratchat::OutboxItem o2;
  o2.client_msg_id = "c_fail_2";
  o2.conversation_id = "c1";
  o2.content = "offline 2";
  o2.next_retry_at = 1000;
  o2.created_at = 200;
  store.enqueueOutbox(o2);

  REQUIRE(store.listDueOutbox(500).empty());
  REQUIRE(store.nextOutboxRetryAt().value_or(0) == 1000);
  store.resetOutboxBackoff();
  const auto due = store.listDueOutbox(500);
  REQUIRE(due.size() == 2);
  REQUIRE(due[0].client_msg_id == "c_fail");
  REQUIRE(due[1].client_msg_id == "c_fail_2");

  // Deleting a confirmed sent message must be rejected.
  REQUIRE_FALSE(store.deleteLocalFailedMessage("c_sent"));
  REQUIRE(store.deleteLocalFailedMessage("c_fail"));
  REQUIRE(store.listMessages("c1", 0, 10).size() == 1);
  REQUIRE(store.listDueOutbox(500).size() == 1);
}

TEST_CASE("Outbox automatically flushes failed sends when network recovers") {
  const auto dir = std::filesystem::temp_directory_path() /
                   ("stratchat_outbox_retry_" + std::to_string(std::random_device{}()));
  {
    stratchat::LocalStore db((dir / "stratchat-im.db").string());
    db.setMeta("current_user", R"({"user_id":"u1"})");
    db.setMeta("access_token", "tok");
    db.setMeta("token_expires_at", "9999999999999");
  }

  // Local HTTP server: first POST /messages returns 503 (retryable), second returns 201.
  int listen_fd = ::socket(AF_INET, SOCK_STREAM, 0);
  REQUIRE(listen_fd >= 0);
  int opt = 1;
  ::setsockopt(listen_fd, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));
  sockaddr_in addr{};
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  addr.sin_port = 0;
  REQUIRE(::bind(listen_fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) == 0);
  REQUIRE(::listen(listen_fd, 8) == 0);
  socklen_t len = sizeof(addr);
  REQUIRE(::getsockname(listen_fd, reinterpret_cast<sockaddr*>(&addr), &len) == 0);
  const uint16_t port = ntohs(addr.sin_port);

  std::atomic<int> post_attempts{0};
  std::atomic<bool> stop_srv{false};
  std::thread server([&]() {
    while (!stop_srv.load()) {
      int fd = ::accept(listen_fd, nullptr, nullptr);
      if (fd < 0) break;
      char buf[4096];
      ssize_t n = ::recv(fd, buf, sizeof(buf) - 1, 0);
      std::string req(n > 0 ? buf : "", n > 0 ? static_cast<size_t>(n) : 0);
      std::string resp;
      if (req.find("POST /api/v1/conversations/c1/messages") != std::string::npos) {
        int attempt = ++post_attempts;
        if (attempt == 1) {
          const std::string body = R"({"code":"internal_error"})";
          resp = "HTTP/1.1 503 Service Unavailable\r\nContent-Type: application/json\r\nContent-Length: " +
                 std::to_string(body.size()) + "\r\nConnection: close\r\n\r\n" + body;
        } else {
          const std::string body =
              R"({"message":{"seq":7,"message_id":"msg_7","client_msg_id":"outbox_1","conversation_id":"c1","sender_id":"u1","sender_type":"user","type":"text","content":"retry me","created_at":1700000000000}})";
          resp = "HTTP/1.1 201 Created\r\nContent-Type: application/json\r\nContent-Length: " +
                 std::to_string(body.size()) + "\r\nConnection: close\r\n\r\n" + body;
        }
      } else {
        const std::string body = R"({"conversations":[],"friends":[],"incoming":[],"outgoing":[]})";
        resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: " +
               std::to_string(body.size()) + "\r\nConnection: close\r\n\r\n" + body;
      }
      ::send(fd, resp.data(), resp.size(), 0);
      ::close(fd);
    }
  });

  struct Capture {
    std::mutex mu;
    std::condition_variable cv;
    bool saw_failed = false;
    bool saw_sent = false;
  } cap;

  stratchat::EngineConfig config;
  config.data_dir = dir.string();
  config.api_base_url = "http://127.0.0.1:" + std::to_string(port);

  {
    stratchat::CoreEngine engine(config, [&](const std::string& raw) {
      auto evt = nlohmann::json::parse(raw, nullptr, false);
      if (evt.is_discarded() || evt.value("type", "") != "snapshot") return;
      for (const auto& m : evt["payload"]["active_messages"]) {
        if (m.value("client_msg_id", "") != "outbox_1") continue;
        std::lock_guard<std::mutex> lk(cap.mu);
        if (m.value("delivery_state", "") == "failed") cap.saw_failed = true;
        if (m.value("delivery_state", "") == "sent" && m.value("seq", 0) == 7) cap.saw_sent = true;
        cap.cv.notify_all();
      }
    });
    engine.start();
    engine.dispatch(R"({"type":"open_conversation","conversation_id":"c1"})");
    engine.dispatch(R"({"id":"s1","type":"send_message","client_msg_id":"outbox_1","content":"retry me"})");

    {
      std::unique_lock<std::mutex> lk(cap.mu);
      REQUIRE(cap.cv.wait_for(lk, std::chrono::seconds(3), [&]() { return cap.saw_failed; }));
    }
    // Simulate network recovery: outbox should automatically flush and deliver without manual retry.
    engine.notifyNetworkChanged();
    {
      std::unique_lock<std::mutex> lk(cap.mu);
      REQUIRE(cap.cv.wait_for(lk, std::chrono::seconds(3), [&]() { return cap.saw_sent; }));
    }
  }

  stop_srv.store(true);
  ::shutdown(listen_fd, SHUT_RDWR);
  ::close(listen_fd);
  if (server.joinable()) server.join();
  REQUIRE(post_attempts.load() == 2);
  std::filesystem::remove_all(dir);
}
