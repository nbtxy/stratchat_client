#include "stratchat/stratchat.h"

#include <cstdlib>
#include <cstring>
#include <memory>
#include <nlohmann/json.hpp>
#include <string>

#include "engine/engine.hpp"
#include "util/json_safe.hpp"

struct StratChatEngine {
  std::unique_ptr<stratchat::CoreEngine> impl;
};

namespace {

char* dupString(const std::string& s) {
  char* buf = static_cast<char*>(std::malloc(s.size() + 1));
  if (!buf) return nullptr;
  std::memcpy(buf, s.data(), s.size());
  buf[s.size()] = '\0';
  return buf;
}

bool parseConfig(const char* config_json, stratchat::EngineConfig& out) {
  if (!config_json) return false;
  auto parsed = nlohmann::json::parse(config_json, nullptr, false);
  if (parsed.is_discarded() || !parsed.is_object()) return false;
  out.data_dir = stratchat::jsonStr(parsed, "data_dir");
  if (out.data_dir.empty()) return false;
  out.api_base_url =
      stratchat::jsonStr(parsed, "api_base_url", "https://stratchat.app");
  out.external_token_storage = stratchat::jsonBool(parsed, "external_token_storage", false);
  out.saved_refresh_token = stratchat::jsonStr(parsed, "saved_refresh_token");
  out.platform = stratchat::jsonStr(parsed, "platform", "cli");
  out.device_id = stratchat::jsonStr(parsed, "device_id");
  out.device_name = stratchat::jsonStr(parsed, "device_name");
  return true;
}

}  // namespace

extern "C" {

const char* stratchat_version(void) { return "0.1.0"; }

StratChatEngine* stratchat_create(const char* config_json,
                                  StratChatEventCallback callback,
                                  void* userdata) {
  stratchat::EngineConfig cfg;
  if (!parseConfig(config_json, cfg)) return nullptr;
  try {
    auto handle = std::make_unique<StratChatEngine>();
    handle->impl = std::make_unique<stratchat::CoreEngine>(
        std::move(cfg), [callback, userdata](const std::string& evt) {
          if (callback) callback(evt.c_str(), userdata);
        });
    return handle.release();
  } catch (...) {
    return nullptr;
  }
}

StratChatEngine* stratchat_create_owned(const char* config_json,
                                        StratChatOwnedEventCallback callback,
                                        void* userdata) {
  stratchat::EngineConfig cfg;
  if (!parseConfig(config_json, cfg)) return nullptr;
  try {
    auto handle = std::make_unique<StratChatEngine>();
    handle->impl = std::make_unique<stratchat::CoreEngine>(
        std::move(cfg), [callback, userdata](const std::string& evt) {
          if (callback) {
            if (char* owned = dupString(evt)) {
              callback(owned, userdata);
            }
          }
        });
    return handle.release();
  } catch (...) {
    return nullptr;
  }
}

void stratchat_start(StratChatEngine* engine) {
  if (engine && engine->impl) engine->impl->start();
}

void stratchat_stop(StratChatEngine* engine) {
  if (engine && engine->impl) engine->impl->stop();
}

void stratchat_destroy(StratChatEngine* engine) { delete engine; }

void stratchat_dispatch(StratChatEngine* engine, const char* cmd_json) {
  if (engine && engine->impl && cmd_json) {
    engine->impl->dispatch(std::string(cmd_json));
  }
}

char* stratchat_get_snapshot(StratChatEngine* engine) {
  if (!engine || !engine->impl) return nullptr;
  try {
    return dupString(engine->impl->getSnapshotJson());
  } catch (...) {
    return nullptr;
  }
}

char* stratchat_get_cached_messages(StratChatEngine* engine, const char* origin,
                                     const char* user_id, const char* conversation_id) {
  if (!engine || !engine->impl || !origin || !user_id || !conversation_id) return nullptr;
  try {
    return dupString(engine->impl->cachedMessagesJson(origin, user_id, conversation_id));
  } catch (...) {
    return nullptr;
  }
}

void stratchat_notify_network_changed(StratChatEngine* engine) {
  if (engine && engine->impl) engine->impl->notifyNetworkChanged();
}

void stratchat_set_foreground(StratChatEngine* engine, bool foreground) {
  if (engine && engine->impl) engine->impl->setForeground(foreground);
}

void stratchat_free_string(char* ptr) { std::free(ptr); }

}  // extern "C"
