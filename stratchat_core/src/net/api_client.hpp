#pragma once

#include "net/network_stats.hpp"

#include <mutex>
#include <nlohmann/json.hpp>
#include <string>

namespace stratchat {

struct HttpResponse {
  int status = 0;
  nlohmann::json body = nlohmann::json::object();
  std::string raw_body;
  std::string error;

  bool ok() const { return status >= 200 && status < 300; }
};

class ApiClient {
 public:
  explicit ApiClient(std::string base_url);

  void setBaseUrl(std::string base_url);
  void setAccessToken(std::string token);
  std::string baseUrl() const;

  HttpResponse request(const std::string& method,
                       const std::string& path,
                       const nlohmann::json* payload = nullptr);

  HttpResponse get(const std::string& path);
  HttpResponse post(const std::string& path, const nlohmann::json& payload);
  HttpResponse patch(const std::string& path, const nlohmann::json& payload);
  HttpResponse put(const std::string& path, const nlohmann::json& payload);
  HttpResponse del(const std::string& path);

  nlohmann::json networkStats() const { return stats_.snapshot(); }

 private:
  NetworkStats stats_;
  mutable std::mutex mu_;
  std::string base_url_;
  std::string access_token_;
};

}  // namespace stratchat
