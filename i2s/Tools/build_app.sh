#!/usr/bin/env bash
# Builds the pure-Polymer i2s macOS app bundle at i2s/dist/i2s.app.
# Usage: bash Tools/build_app.sh [release|debug]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
APP="$ROOT/dist/i2s.app"
CONTENTS="$APP/Contents"

SWIFT_FLAGS=(-c "$CONFIG")
if [ "${POLYMER_DISABLE_SWIFTPM_SANDBOX:-0}" = "1" ]; then
    SWIFT_FLAGS+=(--disable-sandbox)
fi
if [ -n "${POLYMER_SCRATCH_PATH:-}" ]; then
    SWIFT_FLAGS+=(--scratch-path "$POLYMER_SCRATCH_PATH")
fi

bash "$ROOT/Tools/fetch_satoshi.sh" || echo "warning: building without Satoshi; themes that use it draw Geist." >&2

echo "Building I2S ($CONFIG)..."
(cd "$ROOT" && swift build "${SWIFT_FLAGS[@]}")

BIN_DIR="$(cd "$ROOT" && swift build "${SWIFT_FLAGS[@]}" --show-bin-path)"
BIN="$BIN_DIR/I2S"
if [ ! -x "$BIN" ]; then
    echo "error: built binary not found at $BIN" >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

cp "$BIN" "$CONTENTS/MacOS/I2S"
cp -R "$ROOT/Resources/Fonts" "$CONTENTS/Resources/Fonts"
cp "$ROOT/Resources/AppIcon.png" "$CONTENTS/Resources/AppIcon.png"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
fi

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>i2s</string>
	<key>CFBundleDisplayName</key>
	<string>i2s</string>
	<key>CFBundleIdentifier</key>
	<string>com.meimei.player.polymer</string>
	<key>CFBundleVersion</key>
	<string>0.2.0</string>
	<key>CFBundleShortVersionString</key>
	<string>0.2.0</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleExecutable</key>
	<string>I2S</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>LSMinimumSystemVersion</key>
	<string>15.0</string>
	<key>NSAppleMusicUsageDescription</key>
	<string>i2s shows your Apple Music library and playlists when you connect Apple Music.</string>
	<key>NSAppleEventsUsageDescription</key>
	<string>i2s plays, pauses and skips in the Music app when you connect Apple Music.</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSHumanReadableCopyright</key>
	<string>© 2026 pgr. All rights reserved.</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.music</string>
	<key>LSMultipleInstancesProhibited</key>
	<true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "Built: $APP"
