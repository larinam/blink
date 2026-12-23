#!/bin/bash
# Publish one verified, notarized package as a fixed GitHub release. The release
# creates its tag, so a failed attempt leaves no tag behind.
set -euo pipefail
[[ $# -eq 2 ]] || { echo "Usage: scripts/publish-release.sh <version> <package-directory>" >&2; exit 2; }
version="$1"
cd "$2"
: "${GH_TOKEN:?}" "${GITHUB_REPOSITORY:?}" "${GITHUB_SHA:?}"
if [[ "${GITHUB_EVENT_NAME:-}" != push || "${GITHUB_REF:-}" != refs/heads/main ]]; then
    echo "publish-release: releases come only from pushes to main." >&2
    exit 2
fi
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "publish-release: invalid version." >&2; exit 2; }

jq -e --arg sha "$GITHUB_SHA" --arg version "$version" '
    .channel == "release" and .source_revision == $sha and .version == $version and
    .notarized == true and .checksum == "SHA256SUMS.txt" and
    .archive == ("Blink-" + $version + "-build." + .bundle_version + "-macos-arm64.zip")
' build-info.json >/dev/null || { echo "publish-release: the package does not match this build." >&2; exit 1; }
archive="$(jq -er .archive build-info.json)"
[[ "$(shasum -a 256 "$archive")" == "$(cat SHA256SUMS.txt)" ]] \
    || { echo "publish-release: checksum mismatch." >&2; exit 1; }

# A retry may follow a successful publication or a newer release. Never replace
# a release, and never move Latest back to an older version.
tags="$(gh api --paginate "repos/$GITHUB_REPOSITORY/git/matching-refs/tags/v" \
    --jq '.[] | (.ref | ltrimstr("refs/tags/v")) + " " + .object.sha')"
if grep -Fxq "$version $GITHUB_SHA" <<< "$tags"; then
    draft="$(gh release view "v$version" --repo "$GITHUB_REPOSITORY" --json isDraft --jq .isDraft)"
    [[ "$draft" == false ]] || { echo "publish-release: v$version exists without a public release." >&2; exit 1; }
    echo "Blink $version is already published."
    exit 0
fi
released="$(cut -d ' ' -f 1 <<< "$tags")"
highest="$(printf '%s\n' "$released" "$version" | { grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' || true; } | sort -V | tail -n 1)"
if [[ "$highest" != "$version" ]] || grep -Fxq "$version" <<< "$released"; then
    echo "publish-release: $version is taken or older than $highest. Rerun the whole workflow." >&2
    exit 1
fi
gh release create "v$version" "$archive" SHA256SUMS.txt build-info.json \
    --repo "$GITHUB_REPOSITORY" --target "$GITHUB_SHA" --latest \
    --title "Blink $version (preview)" --notes-file release-notes.md
