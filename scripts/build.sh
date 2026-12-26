#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
configuration="${1:-release}"
if [[ "$configuration" != "release" && "$configuration" != "debug" ]]; then
    echo "Usage: scripts/build.sh [release|debug]" >&2
    exit 2
fi
if [[ -n "${BLINK_CHANNEL:-}" && "$BLINK_CHANNEL" != "release" ]] \
    || [[ -n "${BLINK_SOURCE_REVISION:-}" && ! "$BLINK_SOURCE_REVISION" =~ ^[0-9a-f]{40}$ ]]; then
    echo "build: BLINK_CHANNEL must be release, and BLINK_SOURCE_REVISION a full lowercase commit SHA." >&2
    exit 2
fi
# One version identifies a build. The build number only restates it for macOS.
version="${BLINK_VERSION:-$(scripts/next-version.sh --for-build)}"
build_number="$(scripts/build-number.sh "$version")"
swift build -c "$configuration" --arch arm64
binary_path="$(swift build -c "$configuration" --arch arm64 --show-bin-path)"
build_dir="${BLINK_BUILD_DIR:-$PWD/build}"
mkdir -p "$build_dir"
build_dir="$(cd "$build_dir" && pwd)"
bundle_path="$build_dir/Blink.app"
mkdir -p "$bundle_path/Contents/MacOS" "$bundle_path/Contents/Resources"
cp "$binary_path/Blink" "$bundle_path/Contents/MacOS/Blink"
cp Packaging/Info.plist "$bundle_path/Contents/Info.plist"
# Stamp this bundle copy before signing. The tracked Info.plist is never modified.
# Channel and revision are optional identity for packaged downloads.
plist="$bundle_path/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $build_number" "$plist"
[[ -z "${BLINK_CHANNEL:-}" ]] || /usr/libexec/PlistBuddy -c "Add :BlinkChannel string $BLINK_CHANNEL" "$plist"
[[ -z "${BLINK_SOURCE_REVISION:-}" ]] || /usr/libexec/PlistBuddy -c "Add :BlinkSourceRevision string $BLINK_SOURCE_REVISION" "$plist"
cp LICENSE "$bundle_path/Contents/Resources/LICENSE"
swift Tools/make-icon.swift "$build_dir/AppIcon.iconset"
iconutil -c icns "$build_dir/AppIcon.iconset" -o "$bundle_path/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$bundle_path"
codesign --verify --strict "$bundle_path"
echo "Built Blink $version at $bundle_path"
