#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

STATIC_LIB="$REPO_ROOT/macos/Libraries/libkenarnevis_core.a"
FFI_HEADER="$REPO_ROOT/macos/Sources/KenarNevisCoreFFI/include/kenarnevis_coreFFI.h"
SWIFT_BINDINGS="$REPO_ROOT/macos/Sources/KenarNevisCoreBindings/kenarnevis_core.swift"

core_bridge_needs_rebuild() {
  if [ ! -f "$STATIC_LIB" ] || [ ! -f "$FFI_HEADER" ] || [ ! -f "$SWIFT_BINDINGS" ]; then
    return 0
  fi

  local watch_paths=()
  local candidate
  for candidate in \
    "$REPO_ROOT/Cargo.toml" \
    "$REPO_ROOT/Cargo.lock" \
    "$REPO_ROOT/crates/kenarnevis-core/Cargo.toml" \
    "$REPO_ROOT/crates/kenarnevis-core/build.rs" \
    "$REPO_ROOT/crates/kenarnevis-core/src"; do
    if [ -e "$candidate" ]; then
      watch_paths+=("$candidate")
    fi
  done

  if [ ${#watch_paths[@]} -gt 0 ] && [ -n "$(find "${watch_paths[@]}" -type f -newer "$STATIC_LIB" -print -quit)" ]; then
    return 0
  fi

  return 1
}

echo "[verify] Running script unit tests and GLOSSARY.md vocabulary checks..."
node --test scripts/*.test.mjs
node scripts/check-glossary.mjs

echo "[verify] Checking Rust formatting..."
cargo fmt --all -- --check

echo "[verify] Running Rust Clippy..."
cargo clippy --all-targets -- -D warnings

echo "[verify] Running Rust unit & integration tests..."
cargo test

if core_bridge_needs_rebuild; then
  echo "[verify] Rebuilding CoreBridge static library and Swift UniFFI bindings..."
  "$REPO_ROOT/scripts/build-core.sh"
else
  echo "[verify] CoreBridge static library is up to date; skipping rebuild."
fi

echo "[verify] Running native macOS Swift tests..."
"$REPO_ROOT/scripts/test-swift.sh" "$@"

echo "[verify] All checks passed."
