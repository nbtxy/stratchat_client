#pragma once

#include <cstdint>
#include <nlohmann/json.hpp>
#include <string>

namespace stratchat {

inline std::string jsonStr(const nlohmann::json& j,
                           const char* key,
                           const std::string& fallback = "") {
  if (!j.is_object()) return fallback;
  auto it = j.find(key);
  if (it == j.end() || it->is_null()) return fallback;
  if (it->is_string()) return it->get<std::string>();
  return fallback;
}

inline int64_t jsonInt64(const nlohmann::json& j,
                         const char* key,
                         int64_t fallback = 0) {
  if (!j.is_object()) return fallback;
  auto it = j.find(key);
  if (it == j.end() || it->is_null()) return fallback;
  if (it->is_number_integer()) return it->get<int64_t>();
  if (it->is_number_unsigned()) return static_cast<int64_t>(it->get<uint64_t>());
  if (it->is_number_float()) return static_cast<int64_t>(it->get<double>());
  return fallback;
}

inline bool jsonBool(const nlohmann::json& j,
                     const char* key,
                     bool fallback = false) {
  if (!j.is_object()) return fallback;
  auto it = j.find(key);
  if (it == j.end() || it->is_null()) return fallback;
  if (it->is_boolean()) return it->get<bool>();
  if (it->is_number_integer()) return it->get<int64_t>() != 0;
  return fallback;
}

inline nlohmann::json jsonObj(const nlohmann::json& j, const char* key) {
  if (!j.is_object()) return nlohmann::json::object();
  auto it = j.find(key);
  if (it == j.end() || !it->is_object()) return nlohmann::json::object();
  return *it;
}

inline nlohmann::json jsonArr(const nlohmann::json& j, const char* key) {
  if (!j.is_object()) return nlohmann::json::array();
  auto it = j.find(key);
  if (it == j.end() || !it->is_array()) return nlohmann::json::array();
  return *it;
}

}  // namespace stratchat
