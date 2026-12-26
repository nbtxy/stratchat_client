#ifndef STRATCHAT_CORE_H
#define STRATCHAT_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32) || defined(__CYGWIN__)
  #if defined(STRATCHAT_CORE_STATIC)
    #define STRATCHAT_API
  #elif defined(STRATCHAT_CORE_BUILDING)
    #define STRATCHAT_API __declspec(dllexport)
  #else
    #define STRATCHAT_API __declspec(dllimport)
  #endif
#else
  #if defined(__GNUC__) || defined(__clang__)
    #define STRATCHAT_API __attribute__((visibility("default")))
  #else
    #define STRATCHAT_API
  #endif
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct StratChatEngine StratChatEngine;

/// Invoked on the engine's internal event thread with a UTF-8 JSON event payload.
/// `event_json` is valid only for the duration of the callback.
typedef void (*StratChatEventCallback)(const char* event_json, void* userdata);

/// Ownership-transferring callback variant: callee MUST call `stratchat_free_string`.
typedef void (*StratChatOwnedEventCallback)(char* event_json, void* userdata);

/// Returns static semantic version string (do NOT free).
STRATCHAT_API const char* stratchat_version(void);

/// Creates a headless StratChatEngine instance.
/// `config_json` fields:
///   {
///     "data_dir": "/path/to/app/data",
///     "api_base_url": "https://stratchat.app",
///     "platform": "ios" | "macos" | "android" | "windows" | "linux" | "cli",
///     "device_id": "optional-stable-uuid",
///     "external_token_storage": true,
///     "saved_refresh_token": "optional token from this origin's OS credential store",
///     "device_name": "Ryan's MacBook Pro"
///   }
STRATCHAT_API StratChatEngine* stratchat_create(
    const char* config_json,
    StratChatEventCallback callback,
    void* userdata);

STRATCHAT_API StratChatEngine* stratchat_create_owned(
    const char* config_json,
    StratChatOwnedEventCallback callback,
    void* userdata);

/// Starts background sync / WebSocket connections (when a session is loaded).
STRATCHAT_API void stratchat_start(StratChatEngine* engine);

/// Gracefully stops background connections.
STRATCHAT_API void stratchat_stop(StratChatEngine* engine);

/// Stops and destroys the engine. Safe to pass NULL.
STRATCHAT_API void stratchat_destroy(StratChatEngine* engine);

/// Dispatches an async JSON command to the engine's serial actor loop.
/// Example: {"id":"req-1","type":"auth_send_otp","email":"alice@example.com"}
STRATCHAT_API void stratchat_dispatch(StratChatEngine* engine, const char* cmd_json);

/// Returns the authoritative AppSnapshot JSON string.
/// Caller MUST release with `stratchat_free_string`.
STRATCHAT_API char* stratchat_get_snapshot(StratChatEngine* engine);

/// Reads the latest contiguous local page without joining the command queue.
/// Does not select the chat, mark it read or use the network. Call off the UI thread.
/// Returns a JSON array owned by the caller (free with stratchat_free_string).
STRATCHAT_API char* stratchat_get_cached_messages(StratChatEngine* engine,
    const char* origin, const char* user_id, const char* conversation_id);

/// Notifies the engine of network transitions (Wi-Fi <-> Cellular / wake).
STRATCHAT_API void stratchat_notify_network_changed(StratChatEngine* engine);

/// Notifies the engine of foreground/background transitions.
STRATCHAT_API void stratchat_set_foreground(StratChatEngine* engine, bool foreground);

/// Frees heap strings returned by stratchat_core C API functions.
STRATCHAT_API void stratchat_free_string(char* ptr);

#ifdef __cplusplus
}
#endif

#endif  // STRATCHAT_CORE_H
