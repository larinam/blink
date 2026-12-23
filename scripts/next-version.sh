#!/bin/bash
# Print the version this commit should be released as, or nothing if a release
# already contains it. Needs full history and tags.
set -euo pipefail
cd "$(dirname "$0")/.."

pattern='^[0-9]+\.[0-9]+\.[0-9]+$'
base="$(plutil -extract CFBundleShortVersionString raw Packaging/Info.plist)"
[[ "$base" =~ $pattern ]] || { echo "next-version: Info.plist needs a major.minor.patch version." >&2; exit 2; }
tags="$(git tag --list 'v*')"
latest="$(sed 's/^v//' <<< "$tags" | { grep -E "$pattern" || true; } | sort -V | tail -n 1)"
if [[ -z "$latest" ]]; then
    echo "$base"
    exit 0
fi

# Rerunning an older build must not publish its code again as something newer.
if git merge-base --is-ancestor HEAD "refs/tags/v$latest"; then
    exit 0
else
    result=$?
    [[ $result -eq 1 ]] || exit "$result"
fi

# Raising Info.plist starts a new major or minor series. Otherwise count up.
if [[ "$base" != "$latest" && "$(printf '%s\n' "$base" "$latest" | sort -V | tail -n 1)" == "$base" ]]; then
    echo "$base"
else
    echo "${latest%.*}.$((${latest##*.} + 1))"
fi
