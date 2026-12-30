#!/usr/bin/env bash
# Builds the macOS app at studio/dist/Polymer Studio.app.
# Usage: bash Tools/build_app.sh [release|debug]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
APP="$ROOT/dist/Polymer Studio.app"
CONTENTS="$APP/Contents"

(cd "$ROOT" && swift build -c "$CONFIG")
BIN="$(cd "$ROOT" && swift build -c "$CONFIG" --show-bin-path)/PolymerStudio"

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN" "$CONTENTS/MacOS/PolymerStudio"
cp -R "$ROOT/Resources/Fonts" "$CONTENTS/Resources/"

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>Polymer Studio</string>
	<key>CFBundleIdentifier</key>
	<string>com.polymer.studio</string>
	<key>CFBundleVersion</key>
	<string>0.1.0</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1.0</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleExecutable</key>
	<string>PolymerStudio</string>
	<key>LSMinimumSystemVersion</key>
	<string>15.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.music</string>
</dict>
</plist>
EOF
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
echo "Built: $APP"
