#!/usr/bin/env bash
# Builds the macOS app at gristle/dist/Gristle.app.
# Usage: bash Tools/build_app.sh [release|debug]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
APP="$ROOT/dist/Gristle.app"
CONTENTS="$APP/Contents"

(cd "$ROOT" && swift build -c "$CONFIG")
BIN="$(cd "$ROOT" && swift build -c "$CONFIG" --show-bin-path)/Gristle"

rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
cp "$BIN" "$CONTENTS/MacOS/Gristle"
cp -R "$ROOT/Resources/Fonts" "$CONTENTS/Resources/"

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>Gristle</string>
	<key>CFBundleIdentifier</key>
	<string>com.polymer.gristle</string>
	<key>CFBundleVersion</key>
	<string>0.1.0</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1.0</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleExecutable</key>
	<string>Gristle</string>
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
