#!/bin/bash
# Build a sandboxed candidate without credentials. Distribution signing is separate.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
: "${BLINK_BUNDLE_VERSION:?Supply a unique App Store Connect build number}"
[[ "$BLINK_BUNDLE_VERSION" =~ ^[1-9][0-9]*$ ]] || exit 2
export BLINK_BUILD_DIR="${BLINK_BUILD_DIR:-$PWD/build/store}"
export BLINK_CHANNEL=release
export BLINK_SOURCE_REVISION="$(git rev-parse HEAD)"
app="$BLINK_BUILD_DIR/Blink.app"
[[ ! -e "$app" ]] || { echo "Use a fresh store build directory" >&2; exit 1; }
scripts/build.sh release
info="$app/Contents/Info.plist"
plutil -insert BlinkStoreBuild -bool YES "$info"
plutil -insert LSApplicationCategoryType -string public.app-category.healthcare-fitness "$info"
plutil -insert ITSAppUsesNonExemptEncryption -bool NO "$info"
plutil -insert NSHumanReadableCopyright -string '© 2026 Anton Larin' "$info"
plutil -insert CFBundleSupportedPlatforms -json '["MacOSX"]' "$info"
plutil -insert DTPlatformName -string macosx "$info"
plutil -insert DTPlatformVersion -string "$(xcrun --sdk macosx --show-sdk-version)" "$info"
plutil -insert DTSDKName -string "macosx$(xcrun --sdk macosx --show-sdk-version)" "$info"
plutil -insert DTSDKBuild -string "$(xcrun --sdk macosx --show-sdk-build-version)" "$info"
plutil -insert DTXcodeBuild -string "$(xcodebuild -version | awk '/^Build version/{print $3}')" "$info"
plutil -insert DTXcode -string "$(xcodebuild -version | awk '/^Xcode/{split($2,v,".");printf "%02d%d%d",v[1],v[2],v[3]}')" "$info"
plutil -lint "$info" Packaging/PrivacyInfo.xcprivacy Packaging/Store.entitlements
cp Packaging/PrivacyInfo.xcprivacy "$app/Contents/Resources/"
codesign --force --options runtime --entitlements Packaging/Store.entitlements --sign - "$app"
codesign --verify --strict "$app"
codesign -d --xml --entitlements - "$app" | plutil -extract 'com\.apple\.security\.app-sandbox' raw - | grep -qx true
