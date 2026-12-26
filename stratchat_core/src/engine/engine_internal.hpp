#pragma once

#include <chrono>
#include <cstdint>
#include <random>
#include <sstream>
#include <string>

#include "net/api_client.hpp"

namespace stratchat {

inline int64_t nowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

inline std::string randomHex(size_t bytes) {
  static thread_local std::mt19937_64 rng{std::random_device{}()};
  std::uniform_int_distribution<uint32_t> dist(0, 255);
  std::ostringstream oss;
  oss << std::hex;
  for (size_t i = 0; i < bytes; ++i) {
    uint32_t v = dist(rng);
    if (v < 16) oss << '0';
    oss << v;
  }
  return oss.str();
}

inline std::string extractHttpError(const HttpResponse& res) {
  if (res.ok()) return "";
  if (res.body.is_object()) {
    if (auto it = res.body.find("code"); it != res.body.end() && it->is_string()) {
      return it->get<std::string>();
    }
    if (auto it = res.body.find("message");
        it != res.body.end() && it->is_string()) {
      return it->get<std::string>();
    }
    if (auto it = res.body.find("error");
        it != res.body.end() && it->is_string()) {
      return it->get<std::string>();
    }
  }
  if (!res.error.empty()) return res.error;
  if (res.status > 0) return "HTTP error " + std::to_string(res.status);
  return "Network request failed. Please check server URL and connection.";
}

}  // namespace stratchat
