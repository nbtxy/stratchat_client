#include "stratchat/stratchat.h"

#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <iostream>
#include <memory>
#include <mutex>
#include <nlohmann/json.hpp>
#include <string>

using Json = nlohmann::json;

namespace {
struct Commands {
  std::mutex mutex;
  std::condition_variable received;
  std::string pending;
  Json result;
};

void onEvent(const char* text, void* userdata) {
  auto& commands = *static_cast<Commands*>(userdata);
  auto event = Json::parse(text, nullptr, false);
  if (!event.is_object() || event.value("type", "") != "command_result") return;
  auto& payload = event["payload"];
  std::lock_guard lock(commands.mutex);
  if (payload.value("id", "") != commands.pending) return;
  // Tokens belong to this device's session. Never echo them into the terminal.
  auto& data = payload["data"];
  if (data.is_object()) {
    for (auto key : {"access_token", "refresh_token", "dev_code"}) data.erase(key);
  }
  commands.result = std::move(payload);
  commands.received.notify_one();
}

void usage() {
  std::cout << "stratchat-cli " << stratchat_version()
            << "\nUsage: stratchat-cli --data-dir DIR [--server URL]\n"
            << "One JSON command per line.\n"
            << R"({"type":"auth_send_otp","email":"you@example.com"})" << "\n"
            << R"({"type":"auth_verify_otp","email":"you@example.com","code":"123456"})" << "\n"
            << R"({"type":"snapshot"})" << "\n";
}
}  // namespace

int main(int argc, char** argv) {
  Json config = {{"platform", "cli"}, {"device_name", "StratChat CLI"}};
  std::filesystem::path dir;
  for (int i = 1; i < argc; ++i) {
    const std::string option = argv[i];
    if (option == "--version") {
      std::cout << "stratchat-cli " << stratchat_version() << "\n";
      return 0;
    }
    if (option == "--help") { usage(); return 0; }
    if (option == "--data-dir" && i + 1 < argc) dir = argv[++i];
    else if (option == "--server" && i + 1 < argc) config["api_base_url"] = argv[++i];
    else { usage(); return 2; }
  }
  if (dir.empty()) { usage(); return argc == 1 ? 0 : 2; }
  std::error_code ec;
  if (std::filesystem::create_directories(dir, ec)) {
    std::filesystem::permissions(dir, std::filesystem::perms::owner_all, ec);
  }
  if (ec) { std::cerr << ec.message() << "\n"; return 1; }
  config["data_dir"] = dir.string();
  Commands commands;
  std::unique_ptr<StratChatEngine, decltype(&stratchat_destroy)> engine(
      stratchat_create(config.dump().c_str(), onEvent, &commands), stratchat_destroy);
  if (!engine) { std::cerr << "Failed to initialize StratChat.\n"; return 1; }
  stratchat_start(engine.get());
  unsigned long request = 0;
  bool failed = false;
  for (std::string line; std::getline(std::cin, line);) {
    auto command = Json::parse(line, nullptr, false);
    if (!command.is_object() || !command["type"].is_string()) {
      std::cout << R"({"ok":false,"error":"Expected a JSON command with a type"})" << std::endl;
      failed = true;
      continue;
    }
    if (command["type"] == "snapshot") {
      auto result = stratchat_get_snapshot(engine.get());
      std::cout << (result ? result : "{}") << std::endl;
      stratchat_free_string(result);
      continue;
    }
    std::unique_lock lock(commands.mutex);
    commands.result = nullptr;
    commands.pending = "cli_" + std::to_string(++request);
    if (command["id"].is_string()) commands.pending = command["id"].get<std::string>();
    command["id"] = commands.pending;
    stratchat_dispatch(engine.get(), command.dump().c_str());
    if (!commands.received.wait_for(lock, std::chrono::minutes(2), [&] {
          return commands.result.is_object();
        })) {
      std::cerr << "Timed out waiting for command " << request << "\n";
      return 1;
    }
    if (!commands.result.value("ok", false)) failed = true;
    std::cout << commands.result.dump() << std::endl;
  }
  stratchat_stop(engine.get());
  return failed ? 1 : 0;
}
