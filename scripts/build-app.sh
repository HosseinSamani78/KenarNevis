#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

CARGO_PROFILE=release "$REPO_ROOT/scripts/build-core.sh"

echo "[build-app] Compiling release Swift binary..."
swift build -c release --package-path "$REPO_ROOT/macos"

BIN_DIR="$(swift build -c release --package-path "$REPO_ROOT/macos" --show-bin-path)"
APP_NAME="KenarNevis"
APP_BUNDLE="$REPO_ROOT/dist/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR/Fonts"

cp "$BIN_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

if [ -f "$REPO_ROOT/macos/Resources/AppIcon.icns" ]; then
  cp "$REPO_ROOT/macos/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

cp "$REPO_ROOT/macos/Resources/Fonts/"*.ttf "$RESOURCES_DIR/Fonts/"

if [ -d "$BIN_DIR/KenarNevis_KenarNevisKit.bundle" ]; then
  cp -R "$BIN_DIR/KenarNevis_KenarNevisKit.bundle" "$RESOURCES_DIR/"
fi

cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>fa</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>fa</string>
        <string>en</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>KenarNevis</string>
    <key>CFBundleExecutable</key>
    <string>KenarNevis</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.hsforhermes.kenarnevis</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>KenarNevis</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>ATSApplicationFontsPath</key>
    <string>Fonts</string>
</dict>
</plist>
EOF

echo "[build-app] Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "[build-app] Built $APP_BUNDLE"
