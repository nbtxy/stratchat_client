#include "net/ws_session.hpp"

#include <exception>
#include <ixwebsocket/IXNetSystem.h>
#include <spdlog/spdlog.h>

namespace stratchat {

WsSession::WsSession() { ix::initNetSystem(); }

WsSession::~WsSession() { disconnect(); }

void WsSession::connect(const std::string& ws_url,
                        const std::string& access_token,
                        MessageHandler on_message,
                        StateHandler on_state) {
  disconnect();

  updateAccessToken(access_token);
  ws_.setUrl(ws_url);
  ix::WebSocketHttpHeaders headers;
  if (!access_token.empty()) {
    headers["Authorization"] = "Bearer " + access_token;
  }
  ws_.setExtraHeaders(headers);
  ws_.setHandshakeTimeout(12);
  ws_.setPingInterval(25);
  ws_.enableAutomaticReconnection();
  ws_.setMinWaitBetweenReconnectionRetries(1000);
  ws_.setMaxWaitBetweenReconnectionRetries(15000);

  ws_.setOnMessageCallback(
      [this, start = NetworkStats::Clock::now(), on_message = std::move(on_message),
       on_state = std::move(on_state)](const ix::WebSocketMessagePtr& msg) mutable {
        try {
          if (msg->type == ix::WebSocketMessageType::Open) {
            stats_.record(start, true);
            if (on_state) on_state(true);
          } else if (msg->type == ix::WebSocketMessageType::Close ||
                     msg->type == ix::WebSocketMessageType::Error) {
            if (msg->type == ix::WebSocketMessageType::Error) stats_.record(start, false);
            // Reconnect duration includes the library's backoff.
            start = NetworkStats::Clock::now();
            // Apply rotated credentials on the socket thread before the next handshake.
            {
              std::lock_guard<std::mutex> lock(token_mu_);
              if (!latest_token_.empty()) {
                ws_.setExtraHeaders({{"Authorization", "Bearer " + latest_token_}});
              }
            }
            if (on_state) on_state(false);
          } else if (msg->type == ix::WebSocketMessageType::Message) {
            if (on_message && msg->str != "pong") {
              on_message(msg->str);
            }
          }
        } catch (const std::exception& ex) {
          spdlog::error("WsSession callback exception: {}", ex.what());
        } catch (...) {
          spdlog::error("WsSession callback unknown exception");
        }
      });

  running_ = true;
  ws_.start();
}

void WsSession::updateAccessToken(const std::string& token) {
  std::lock_guard<std::mutex> lock(token_mu_);
  latest_token_ = token;
}

void WsSession::disconnect() {
  if (running_) {
    running_ = false;
    ws_.stop();
  }
}

bool WsSession::sendText(const std::string& text) {
  if (!isConnected()) return false;
  auto info = ws_.sendText(text);
  return info.success;
}

bool WsSession::isConnected() const {
  return ws_.getReadyState() == ix::ReadyState::Open;
}

}  // namespace stratchat
