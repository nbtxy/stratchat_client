cmake_minimum_required(VERSION 3.22)
project(stratchat_core VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
set(CMAKE_POLICY_VERSION_MINIMUM 3.5 CACHE STRING "" FORCE)

option(STRATCHAT_BUILD_TESTS "Build stratchat_core unit tests" ON)
option(STRATCHAT_BUILD_CLI "Build headless stratchat-cli binary" ON)
option(STRATCHAT_BUILD_SHARED "Build shared library instead of static library" OFF)

find_package(Threads REQUIRED)
include(FetchContent)

# 1. nlohmann/json (header-only)
FetchContent_Declare(
  nlohmann_json
  URL https://github.com/nlohmann/json/releases/download/v3.11.3/json.tar.xz
  DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)
set(JSON_BuildTests OFF CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(nlohmann_json)

# 2. spdlog (logging)
FetchContent_Declare(
  spdlog
  GIT_REPOSITORY https://github.com/gabime/spdlog.git
  GIT_TAG v1.15.0
  GIT_SHALLOW TRUE
)
set(SPDLOG_BUILD_EXAMPLE OFF CACHE BOOL "" FORCE)
set(SPDLOG_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(SPDLOG_USE_STD_FORMAT ON CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(spdlog)

# 3. SQLiteCpp + bundled sqlite3 amalgamation (consistent SQLite across iOS/macOS/Android/Win)
FetchContent_Declare(
  SQLiteCpp
  GIT_REPOSITORY https://github.com/SRombauts/SQLiteCpp.git
  GIT_TAG 3.3.2
  GIT_SHALLOW TRUE
)
set(SQLITECPP_RUN_CPPLINT OFF CACHE BOOL "" FORCE)
set(SQLITECPP_RUN_CPPCHECK OFF CACHE BOOL "" FORCE)
set(SQLITECPP_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(SQLITECPP_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(SQLITECPP_INTERNAL_SQLITE ON CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(SQLiteCpp)

# 4. IXWebSocket (TLS WebSocket + HTTP Client; uses native Security.framework on Apple)
FetchContent_Declare(
  ixwebsocket
  GIT_REPOSITORY https://github.com/machinezone/IXWebSocket.git
  GIT_TAG v11.4.5
  GIT_SHALLOW TRUE
)
set(USE_TLS ON CACHE BOOL "" FORCE)
set(USE_ZLIB ON CACHE BOOL "" FORCE)
set(IXWEBSOCKET_INSTALL OFF CACHE BOOL "" FORCE)
if(APPLE)
  set(USE_OPEN_SSL OFF CACHE BOOL "" FORCE)
  set(USE_MBED_TLS OFF CACHE BOOL "" FORCE)
else()
  set(USE_OPEN_SSL ON CACHE BOOL "" FORCE)
endif()
FetchContent_MakeAvailable(ixwebsocket)

set(STRATCHAT_CORE_SOURCES
  src/storage/local_store.cpp
  src/net/api_client.cpp
  src/net/ws_session.cpp
  src/engine/executor.cpp
  src/engine/engine.cpp
  src/engine/engine_sync.cpp
  src/engine/engine_outbox.cpp
  src/engine/engine_commands.cpp
  src/ffi/stratchat_c_api.cpp
)

if(STRATCHAT_BUILD_SHARED)
  add_library(stratchat_core SHARED ${STRATCHAT_CORE_SOURCES})
else()
  add_library(stratchat_core STATIC ${STRATCHAT_CORE_SOURCES})
  target_compile_definitions(stratchat_core PUBLIC STRATCHAT_CORE_STATIC=1)
endif()

add_library(stratchat::core ALIAS stratchat_core)

target_include_directories(stratchat_core
  PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:include>
  PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src
)

target_compile_definitions(stratchat_core PRIVATE STRATCHAT_CORE_BUILDING=1)

if(MSVC)
  target_compile_options(stratchat_core PRIVATE /W4 /permissive-)
else()
  target_compile_options(stratchat_core PRIVATE
    -Wall -Wextra -Wpedantic
    -fvisibility=hidden
    $<$<COMPILE_LANGUAGE:CXX>:-fvisibility-inlines-hidden>
  )
endif()

target_link_libraries(stratchat_core
  PUBLIC
    Threads::Threads
  PRIVATE
    nlohmann_json::nlohmann_json
    spdlog::spdlog
    SQLiteCpp
    sqlite3
    ixwebsocket
)

if(STRATCHAT_BUILD_CLI AND NOT IOS)
  add_executable(stratchat_cli bindings/cli/main.cpp)
  set_target_properties(stratchat_cli PROPERTIES OUTPUT_NAME "stratchat-cli")
  target_link_libraries(stratchat_cli PRIVATE stratchat_core nlohmann_json::nlohmann_json)
endif()

if(STRATCHAT_BUILD_TESTS AND NOT IOS)
  enable_testing()
  FetchContent_Declare(
    Catch2
    GIT_REPOSITORY https://github.com/catchorg/Catch2.git
    GIT_TAG v3.7.1
    GIT_SHALLOW TRUE
  )
  FetchContent_MakeAvailable(Catch2)

  add_executable(stratchat_core_tests tests/core_tests.cpp)
  target_include_directories(stratchat_core_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
  target_link_libraries(stratchat_core_tests PRIVATE
    stratchat_core
    SQLiteCpp
    ixwebsocket
    nlohmann_json::nlohmann_json
    Catch2::Catch2WithMain
  )
  add_test(NAME stratchat_core_tests COMMAND stratchat_core_tests)
endif()
