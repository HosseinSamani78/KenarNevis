#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

PROFILE="${CARGO_PROFILE:-release}"
if [ "$PROFILE" = "release" ]; then
  CARGO_FLAGS=(--release)
  TARGET_DIR="$REPO_ROOT/target/release"
else
  CARGO_FLAGS=()
  TARGET_DIR="$REPO_ROOT/target/debug"
fi

echo "[build-core] Building kenarnevis-core ($PROFILE)..."
cargo build -p kenarnevis-core "${CARGO_FLAGS[@]}"

DYLIB_PATH="$TARGET_DIR/libkenarnevis_core.dylib"
STATICLIB_PATH="$TARGET_DIR/libkenarnevis_core.a"

OUT_TMP="$(mktemp -d)"
trap 'rm -rf "$OUT_TMP"' EXIT

echo "[build-core] Generating Swift UniFFI bindings..."
cargo run -p kenarnevis-core --bin uniffi-bindgen "${CARGO_FLAGS[@]}" -- \
  generate \
  --library "$DYLIB_PATH" \
  --language swift \
  --out-dir "$OUT_TMP"

FFI_DIR="$REPO_ROOT/macos/Sources/KenarNevisCoreFFI"
SWIFT_BINDINGS_DIR="$REPO_ROOT/macos/Sources/KenarNevisCoreBindings"
LIB_DIR="$REPO_ROOT/macos/Libraries"

mkdir -p "$FFI_DIR/include" "$SWIFT_BINDINGS_DIR" "$LIB_DIR"

cp "$OUT_TMP/kenarnevis_coreFFI.h" "$FFI_DIR/include/kenarnevis_coreFFI.h"
cat > "$FFI_DIR/include/module.modulemap" <<'EOF'
module kenarnevis_coreFFI {
    header "kenarnevis_coreFFI.h"
    export *
}
EOF
cat > "$FFI_DIR/shim.c" <<'EOF'
// Intentional anchor translation unit for SwiftPM C target discovery.
void kenarnevis_core_ffi_anchor(void) {}
EOF

cp "$OUT_TMP/kenarnevis_core.swift" "$SWIFT_BINDINGS_DIR/kenarnevis_core.swift"
cp "$STATICLIB_PATH" "$LIB_DIR/libkenarnevis_core.a"

echo "[build-core] Ready:"
echo "  Static lib : $LIB_DIR/libkenarnevis_core.a"
echo "  FFI header : $FFI_DIR/include/kenarnevis_coreFFI.h"
echo "  Swift file : $SWIFT_BINDINGS_DIR/kenarnevis_core.swift"
