#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode=local
case "${1:-}" in
    --prepare|--notarize) mode="$1"; shift ;;
esac
if [[ $# -ne 0 && $# -ne 2 ]]; then
    echo "Usage: scripts/package-release.sh [--prepare|--notarize] [<version> <build-number>]" >&2
    exit 2
fi

# CI supplies the version and build number. Local packages use Info.plist.
version="${1:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Packaging/Info.plist)}"
bundle_version="${2:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Packaging/Info.plist)}"
minimum_macos="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Packaging/Info.plist)"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$bundle_version" =~ ^[0-9]+$ \
    || ! "$minimum_macos" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "package-release: expected a numeric major.minor.patch version, build number, and minimum macOS version." >&2
    exit 2
fi

# The recorded source revision must describe exactly what is packaged: SwiftPM
# would also compile an untracked source file, so only ignored files may differ.
if [[ -n "$(git status --porcelain --untracked-files=all)" ]]; then
    echo "package-release: commit or remove changed and untracked files before packaging." >&2
    exit 2
fi
revision="$(git rev-parse HEAD)"
archive="Blink-${version}-build.${bundle_version}-macos-arm64.zip"
checksum="SHA256SUMS.txt"
output_dir="$PWD/build/releases/v$version"
title="Blink $version (build $bundle_version)"
note="This release is fixed: its download is never replaced."
if [[ -e "$output_dir" ]]; then
    echo "package-release: $output_dir already exists; move it aside before packaging again." >&2
    exit 3
fi

mkdir -p "$PWD/build/releases"
staging_root="$(mktemp -d "$PWD/build/.blink-release.XXXXXX")"
trap 'rm -rf "$staging_root"' EXIT
mkdir -p "$staging_root/package" "$staging_root/output" "$staging_root/verify"

# Assemble into a fresh directory so an existing local app or old bundle resource
# cannot enter the release. The normal build/Blink.app is left untouched.
products="$staging_root/products"
if [[ "$mode" != local ]]; then
    products="$PWD/build/signing"
fi
if [[ "$mode" != --notarize ]]; then
    [[ ! -e "$products" ]] || { echo "Build directory already exists" >&2; exit 3; }
    BLINK_BUILD_DIR="$products" BLINK_VERSION="$version" BLINK_BUNDLE_VERSION="$bundle_version" BLINK_CHANNEL=release \
        BLINK_SOURCE_REVISION="$revision" scripts/build.sh release
fi
bundle="$products/Blink.app"
check_identity() {
    local info="$1/Contents/Info.plist"
    [[ "$(plutil -extract CFBundleIdentifier raw "$info")" == com.wellkernel.blink &&
       "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$version" &&
       "$(plutil -extract CFBundleVersion raw "$info")" == "$bundle_version" &&
       "$(plutil -extract BlinkChannel raw "$info")" == release &&
       "$(plutil -extract BlinkSourceRevision raw "$info")" == "$revision" ]] ||
        { echo "package-release: unexpected bundle identity" >&2; exit 3; }
}
check_identity "$bundle"
codesign --verify --strict "$bundle"
if [[ "$(lipo -archs "$bundle/Contents/MacOS/Blink")" != "arm64" ]]; then
    echo "package-release: expected an arm64-only executable." >&2
    exit 3
fi
signature="$(codesign -dvv "$bundle" 2>&1)"
if [[ "$signature" != *"Signature=adhoc"* ]]; then
    echo "package-release: expected a fresh ad-hoc build." >&2
    exit 3
fi

if [[ "$mode" == --prepare ]]; then
    exit 0
fi
notarized=false
template=Packaging/INSTALL-local.md
if [[ "$mode" == --notarize ]]; then
    scripts/notarize.sh "$bundle"
    template=Packaging/INSTALL.md
    notarized=true
fi
ditto "$bundle" "$staging_root/package/Blink.app"
cp LICENSE "$staging_root/package/LICENSE"
escape() { printf '%s' "$1" | sed -e 's/[\\|&]/\\&/g'; }
sed -e "s|@RELEASE_TITLE@|$(escape "$title")|g" \
    -e "s|@CHANNEL_NOTE@|$(escape "$note")|g" \
    -e "s|@MINIMUM_MACOS@|$minimum_macos|g" \
    -e "s|@ARCHIVE@|$archive|g" \
    -e "s|@CHECKSUM@|$checksum|g" \
    -e "s|@SOURCE_REF@|$revision|g" \
    "$template" > "$staging_root/package/INSTALL.md"
if grep -q '@[A-Z_]*@' "$staging_root/package/INSTALL.md"; then
    echo "package-release: INSTALL.md has an unrendered placeholder." >&2
    exit 3
fi
cp "$staging_root/package/INSTALL.md" "$staging_root/output/release-notes.md"

ditto -c -k --sequesterRsrc "$staging_root/package" "$staging_root/output/$archive"

# Verify the app after the same ZIP round trip a recipient performs. Do not
# launch it here: that could affect the developer's windows and saved state.
ditto -x -k "$staging_root/output/$archive" "$staging_root/verify"
extracted="$staging_root/verify/Blink.app"
codesign --verify --strict "$extracted"
test -x "$extracted/Contents/MacOS/Blink"
cmp "$bundle/Contents/MacOS/Blink" "$extracted/Contents/MacOS/Blink"
cmp LICENSE "$extracted/Contents/Resources/LICENSE"
cmp LICENSE "$staging_root/verify/LICENSE"
cmp "$staging_root/package/INSTALL.md" "$staging_root/verify/INSTALL.md"
check_identity "$extracted"
if [[ "$mode" == --notarize ]]; then
    scripts/verify-developer-id.sh "$extracted"
fi
(
    cd "$staging_root/output"
    shasum -a 256 "$archive" > "$checksum"
    shasum -a 256 -c "$checksum"
)
cat > "$staging_root/output/build-info.json" <<JSON
{
  "channel": "release",
  "notarized": $notarized,
  "version": "$version",
  "bundle_version": "$bundle_version",
  "source_revision": "$revision",
  "archive": "$archive",
  "checksum": "$checksum",
  "minimum_macos": "$minimum_macos"
}
JSON

# Publish the complete local artifact set only after all packaging checks pass.
mv "$staging_root/output" "$output_dir"
echo "Packaged $output_dir/$archive"
echo "Checksum: $output_dir/$checksum"
echo "Release notes: $output_dir/release-notes.md"
echo "Build info: $output_dir/build-info.json"
