#!/usr/bin/env bash
set -euo pipefail

# Build & test C++20 stratchat_core, produce StratChatCoreFFI.xcframework, and verify Apple targets.
ROOT="$(cd "$(dirname "$0")" && pwd)"
CORE_DIR="$ROOT/stratchat_core"

log() {
  echo ""
  echo "================================================================"
  echo "==> $1"
  echo "================================================================"
}

log "1. Building & testing C++20 stratchat_core (macOS Debug)"
cmake --preset macos-debug -S "$CORE_DIR"
cmake --build "$CORE_DIR/build/macos-debug" -j
ctest --test-dir "$CORE_DIR/build/macos-debug" --output-on-failure

log "2. Building StratChatCoreFFI.xcframework (macOS + iOS + iOS Simulator)"
bash "$CORE_DIR/bindings/apple/build-xcframework.sh"

log "3. Building stratchat_mac (SwiftPM)"
swift build --package-path "$ROOT/stratchat_apple/stratchat_mac"

log "All StratChat Apple core + macOS checks succeeded!"
