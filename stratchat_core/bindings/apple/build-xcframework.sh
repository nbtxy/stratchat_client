#!/usr/bin/env bash
set -euo pipefail

# Builds StratChatCoreFFI.xcframework for macOS (arm64+x86_64), iOS (arm64), and iOS Simulator (arm64+x86_64).
CORE_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
OUT_DIR="${1:-$CORE_DIR/build/apple}"
XCFRAMEWORK="$OUT_DIR/StratChatCoreFFI.xcframework"
CACHE_DEPS="$CORE_DIR/build/macos-debug/_deps"

mkdir -p "$OUT_DIR"

REUSE_ARGS=()
if [[ -d "$CACHE_DEPS/nlohmann_json-src" ]]; then
  REUSE_ARGS+=(
    "-DFETCHCONTENT_SOURCE_DIR_NLOHMANN_JSON=$CACHE_DEPS/nlohmann_json-src"
    "-DFETCHCONTENT_SOURCE_DIR_SPDLOG=$CACHE_DEPS/spdlog-src"
    "-DFETCHCONTENT_SOURCE_DIR_SQLITECPP=$CACHE_DEPS/sqlitecpp-src"
    "-DFETCHCONTENT_SOURCE_DIR_IXWEBSOCKET=$CACHE_DEPS/ixwebsocket-src"
  )
fi

build_slice() {
  local name="$1"
  local sysname="$2"
  local sysroot="$3"
  local archs="$4"
  local extra_flags="${5:-}"
  local bdir="$OUT_DIR/cmake-$name"

  if [[ -f "$bdir/CMakeCache.txt" ]] && ! grep -q "^CMAKE_HOME_DIRECTORY:INTERNAL=$CORE_DIR$" "$bdir/CMakeCache.txt"; then
    rm -rf "$bdir"
  fi

  cmake -S "$CORE_DIR" -B "$bdir" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME="$sysname" \
    -DCMAKE_OSX_SYSROOT="$sysroot" \
    -DCMAKE_OSX_ARCHITECTURES="$archs" \
    -DSTRATCHAT_BUILD_TESTS=OFF \
    -DSTRATCHAT_BUILD_CLI=OFF \
    "${REUSE_ARGS[@]}" \
    $extra_flags

  cmake --build "$bdir" -j --target stratchat_core

  local libs=(
    "$bdir/libstratchat_core.a"
    "$bdir/_deps/sqlitecpp-build/libSQLiteCpp.a"
    "$bdir/_deps/sqlitecpp-build/sqlite3/libsqlite3.a"
    "$bdir/_deps/spdlog-build/libspdlog.a"
    "$bdir/_deps/ixwebsocket-build/libixwebsocket.a"
  )
  libtool -static -o "$OUT_DIR/libstratchat_core_$name.a" "${libs[@]}"
}

echo "==> Building macOS slice..."
build_slice "macos" "Darwin" "macosx" "arm64;x86_64" "-DCMAKE_OSX_DEPLOYMENT_TARGET=14.0"

echo "==> Building iOS device slice..."
build_slice "ios" "iOS" "iphoneos" "arm64" "-DCMAKE_OSX_DEPLOYMENT_TARGET=17.0"

echo "==> Building iOS simulator slice..."
build_slice "iossim" "iOS" "iphonesimulator" "arm64;x86_64" "-DCMAKE_OSX_DEPLOYMENT_TARGET=17.0"

HEADERS_DIR="$OUT_DIR/headers"
rm -rf "$HEADERS_DIR" "$XCFRAMEWORK"
mkdir -p "$HEADERS_DIR/stratchat"
cp "$CORE_DIR/include/stratchat/stratchat.h" "$HEADERS_DIR/stratchat/"
cp "$CORE_DIR/bindings/apple/module.modulemap" "$HEADERS_DIR/"

xcodebuild -create-xcframework \
  -library "$OUT_DIR/libstratchat_core_macos.a" -headers "$HEADERS_DIR" \
  -library "$OUT_DIR/libstratchat_core_ios.a" -headers "$HEADERS_DIR" \
  -library "$OUT_DIR/libstratchat_core_iossim.a" -headers "$HEADERS_DIR" \
  -output "$XCFRAMEWORK"

echo "==> Built $XCFRAMEWORK"
