#!/bin/bash
#
# Builds KeystoneProjector and wraps it into a proper .app bundle.
# A bundle is required so macOS attaches the Screen Recording (TCC) permission
# to a stable app identity instead of the bare terminal binary.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="KeystoneProjector"
BUILD_CONFIG="release"
APP_DIR="$ROOT/build/${APP_NAME}.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"

echo "==> Compiling ($BUILD_CONFIG)…"
cd "$ROOT"
swift build -c "$BUILD_CONFIG"

BIN_PATH="$(swift build -c "$BUILD_CONFIG" --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "error: built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling app bundle…"
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>Keystone Projector</string>
    <key>CFBundleIdentifier</key>
    <string>com.keystoneprojector.app</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Keystone Projector captures your desktop so it can be warped and sent to your projector.</string>
</dict>
</plist>
PLIST

# Ad-hoc code signature keeps the app's TCC identity stable across launches.
echo "==> Ad-hoc signing…"
codesign --force --deep --sign - "$APP_DIR" >/dev/null 2>&1 || \
    echo "warning: codesign failed; the app will still run but may re-prompt for permission"

echo "==> Done: $APP_DIR"
echo "    Launch with: open \"$APP_DIR\""
