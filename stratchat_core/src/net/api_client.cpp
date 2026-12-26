#include "net/api_client.hpp"

#include <ixwebsocket/IXHttpClient.h>
#include <ixwebsocket/IXNetSystem.h>

namespace stratchat {

ApiClient::ApiClient(std::string base_url) {
  ix::initNetSystem();
  setBaseUrl(std::move(base_url));
}

void ApiClient::setBaseUrl(std::string base_url) {
  while (!base_url.empty() && base_url.back() == '/') {
    base_url.pop_back();
  }
  std::lock_guard<std::mutex> lk(mu_);
  base_url_ = std::move(base_url);
}

void ApiClient::setAccessToken(std::string token) {
  std::lock_guard<std::mutex> lk(mu_);
  access_token_ = std::move(token);
}

std::string ApiClient::baseUrl() const {
  std::lock_guard<std::mutex> lk(mu_);
  return base_url_;
}

HttpResponse ApiClient::request(const std::string& method,
                                const std::string& path,
                                const nlohmann::json* payload) {
  const auto start = NetworkStats::Clock::now();
  std::string base_url;
  std::string access_token;
  {
    std::lock_guard<std::mutex> lk(mu_);
    base_url = base_url_;
    access_token = access_token_;
  }
  ix::HttpClient client(false);
  auto args = client.createRequest();
  args->connectTimeout = 10;
  args->transferTimeout = 20;
  args->followRedirects = false;

  ix::WebSocketHttpHeaders headers;
  headers["Accept"] = "application/json";
  if (!access_token.empty()) {
    headers["Authorization"] = "Bearer " + access_token;
  }
  std::string body_str;
  if (payload != nullptr) {
    headers["Content-Type"] = "application/json";
    body_str = payload->dump();
  }
  args->extraHeaders = headers;

  const std::string url = base_url + path;
  ix::HttpResponsePtr raw;
  if (method == "GET") {
    raw = client.get(url, args);
  } else if (method == "POST") {
    raw = client.post(url, body_str, args);
  } else if (method == "PATCH") {
    raw = client.patch(url, body_str, args);
  } else if (method == "PUT") {
    raw = client.put(url, body_str, args);
  } else if (method == "DELETE") {
    raw = client.Delete(url, args);
  } else {
    raw = client.request(url, method, body_str, args);
  }

  stats_.record(start, raw && raw->errorCode == ix::HttpErrorCode::Ok &&
                        raw->statusCode >= 200 && raw->statusCode < 300);
  HttpResponse out;
  if (!raw) {
    out.error = "Null HTTP response";
    return out;
  }
  out.status = raw->statusCode;
  out.raw_body = raw->body;
  if (raw->errorCode != ix::HttpErrorCode::Ok) {
    out.error = raw->errorMsg;
  }
  if (!raw->body.empty()) {
    auto parsed = nlohmann::json::parse(raw->body, nullptr, false);
    if (!parsed.is_discarded()) {
      out.body = std::move(parsed);
    }
  }
  return out;
}

HttpResponse ApiClient::get(const std::string& path) {
  return request("GET", path, nullptr);
}

HttpResponse ApiClient::post(const std::string& path,
                             const nlohmann::json& payload) {
  return request("POST", path, &payload);
}

HttpResponse ApiClient::patch(const std::string& path,
                              const nlohmann::json& payload) {
  return request("PATCH", path, &payload);
}

HttpResponse ApiClient::put(const std::string& path,
                            const nlohmann::json& payload) {
  return request("PUT", path, &payload);
}

HttpResponse ApiClient::del(const std::string& path) {
  return request("DELETE", path, nullptr);
}

}  // namespace stratchat
