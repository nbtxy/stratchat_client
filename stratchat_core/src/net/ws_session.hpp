#pragma once

#include "net/network_stats.hpp"

#include <functional>
#include <mutex>
#include <ixwebsocket/IXWebSocket.h>
#include <string>

namespace stratchat {

class WsSession {
 public:
  using MessageHandler = std::function<void(const std::string& payload)>;
  using StateHandler = std::function<void(bool connected)>;

  WsSession();
  ~WsSession();

  void connect(const std::string& ws_url,
               const std::string& access_token,
               MessageHandler on_message,
               StateHandler on_state);
  void updateAccessToken(const std::string& token);
  void disconnect();
  bool sendText(const std::string& text);
  bool isConnected() const;

  nlohmann::json networkStats() const { return stats_.snapshot(); }

 private:
  NetworkStats stats_;
  std::mutex token_mu_;
  std::string latest_token_;
  ix::WebSocket ws_;
  bool running_ = false;
};

}  // namespace stratchat
