#!/usr/bin/env bash
# Builds i2s for iPhone and iPad on a Mac with Xcode, unsigned:
#   bash Tools/build_ios_app.sh [device|simulator] [release|debug]
# device:    dist/ios/i2s.app and dist/ios/i2s-unsigned.ipa (sign it to install; see Docs/IOS.md)
# simulator: dist/ios-simulator/i2s.app, ad-hoc signed, for `xcrun simctl install`
# The app is the same I2S target as on the desktop; on iOS it shows the phone screens.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KIND="${1:-device}"
CONFIG="${2:-release}"
BUNDLE_ID="${I2S_BUNDLE_ID:-com.meimei.player.polymer}"
VERSION="${I2S_VERSION:-0.2.0}"
BUILD="${I2S_BUILD:-1}"
MIN_OS=18.0

case "$KIND" in
    device) SDK_NAME=iphoneos; TRIPLE="arm64-apple-ios$MIN_OS"; OUT="$ROOT/dist/ios"; PLATFORM=iPhoneOS ;;
    simulator) SDK_NAME=iphonesimulator; TRIPLE="$(uname -m)-apple-ios$MIN_OS-simulator"; OUT="$ROOT/dist/ios-simulator"; PLATFORM=iPhoneSimulator ;;
    *) echo "usage: build_ios_app.sh [device|simulator] [release|debug]" >&2; exit 2 ;;
esac
SDK="$(xcrun --sdk "$SDK_NAME" --show-sdk-path)"
SCRATCH="$ROOT/.build-ios-$KIND"

echo "Building I2S for $TRIPLE ($CONFIG)..."
FLAGS=(-c "$CONFIG" --product I2S --scratch-path "$SCRATCH" --triple "$TRIPLE" --sdk "$SDK")
(cd "$ROOT" && swift build "${FLAGS[@]}")
BIN="$(cd "$ROOT" && swift build "${FLAGS[@]}" --show-bin-path)/I2S"
[ -x "$BIN" ] || { echo "error: built binary not found at $BIN" >&2; exit 1; }

APP="$OUT/i2s.app"
rm -rf "$OUT"
mkdir -p "$APP"
cp "$BIN" "$APP/I2S"
cp -R "$ROOT/Resources/Fonts" "$APP/Fonts"

# Home screen icons from the app icon (sips ships with macOS).

for spec in "60x60@2x:120" "60x60@3x:180" "76x76@2x:152" "83.5x83.5@2x:167"; do
    name="AppIcon${spec%%:*}"; px="${spec##*:}"
    sips -z "$px" "$px" "$ROOT/Resources/AppIcon.png" --out "$APP/$name.png" >/dev/null
done

cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>i2s</string>
	<key>CFBundleDisplayName</key><string>i2s</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
	<key>CFBundleVersion</key><string>$BUILD</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleExecutable</key><string>I2S</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleSupportedPlatforms</key><array><string>$PLATFORM</string></array>
	<key>MinimumOSVersion</key><string>$MIN_OS</string>
	<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
	<key>UIRequiredDeviceCapabilities</key><array><string>arm64</string><string>metal</string></array>
	<key>CFBundleIcons</key><dict><key>CFBundlePrimaryIcon</key><dict>
		<key>CFBundleIconFiles</key><array><string>AppIcon60x60</string></array></dict></dict>
	<key>CFBundleIcons~ipad</key><dict><key>CFBundlePrimaryIcon</key><dict>
		<key>CFBundleIconFiles</key><array><string>AppIcon60x60</string><string>AppIcon76x76</string><string>AppIcon83.5x83.5</string></array></dict></dict>
	<key>UIApplicationSceneManifest</key><dict>
		<key>UIApplicationSupportsMultipleScenes</key><false/>
	</dict>
	<key>UILaunchScreen</key><dict/>
	<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string></array>
	<key>UISupportedInterfaceOrientations~ipad</key><array>
		<string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationPortraitUpsideDown</string>
		<string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
	<key>UIStatusBarStyle</key><string>UIStatusBarStyleLightContent</string>
	<key>UIViewControllerBasedStatusBarAppearance</key><true/>
	<key>UIBackgroundModes</key><array><string>audio</string></array>
	<key>UIFileSharingEnabled</key><true/>
	<key>LSSupportsOpeningDocumentsInPlace</key><true/>
	<key>CADisableMinimumFrameDurationOnPhone</key><true/>
	<key>ITSAppUsesNonExemptEncryption</key><false/>
	<key>NSHumanReadableCopyright</key><string>© 2026 pgr. All rights reserved.</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Info.plist" >/dev/null

if [ "$KIND" = simulator ]; then
    codesign --force --sign - "$APP" >/dev/null
    echo "Built: $APP"
else
    (cd "$OUT" && mkdir -p Payload && cp -R i2s.app Payload/ && zip -qry i2s-unsigned.ipa Payload && rm -rf Payload)
    echo "Built: $APP and $OUT/i2s-unsigned.ipa (unsigned)"
fi
