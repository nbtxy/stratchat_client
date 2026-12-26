#pragma once

#include <atomic>
#include <chrono>
#include <cstdint>
#include <nlohmann/json.hpp>

namespace stratchat {

// Session-local counters only. No URLs, credentials or message data.
class NetworkStats {
 public:
  using Clock = std::chrono::steady_clock;
  void record(Clock::time_point start, bool ok) {
    total_ms_ += std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - start).count();
    if (ok) ++successes_;
    ++attempts_;
  }
  nlohmann::json snapshot() const {
    auto attempts = attempts_.load();
    auto successes = successes_.load();
    auto ms = total_ms_.load();
    return {{"attempts", attempts}, {"successes", successes}, {"total_ms", ms},
            {"average_ms", attempts ? double(ms) / attempts : 0.0},
            {"success_rate", attempts ? nlohmann::json(double(successes) / attempts) : nlohmann::json(nullptr)}};
  }
 private:
  std::atomic<int64_t> attempts_{0}, successes_{0}, total_ms_{0};
};

}  // namespace stratchat
