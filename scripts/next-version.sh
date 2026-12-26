#!/bin/bash
# Print the version this commit should be released as, or nothing if a release
# already contains it. Needs full history and tags.
#
# With --for-build, always print a version: the first release that contains this
# commit, or the one it would become. Without full history and tags that cannot be
# known, so it warns and uses the version in Info.plist.
set -euo pipefail
cd "$(dirname "$0")/.."
for_build=false
case "$*" in
    "") ;;
    --for-build) for_build=true ;;
    *) echo "Usage: scripts/next-version.sh [--for-build]" >&2; exit 2 ;;
esac

pattern='^[0-9]+\.[0-9]+\.[0-9]+$'
base="$(plutil -extract CFBundleShortVersionString raw Packaging/Info.plist)"
[[ "$base" =~ $pattern ]] || { echo "next-version: Info.plist needs a major.minor.patch version." >&2; exit 2; }
unknown() {
    echo "next-version: $1, so this build uses $base from Info.plist. In a clone, git fetch --tags (and --unshallow) gives the right version." >&2
    echo "$base"
    exit 0
}
if [[ "$for_build" == true && ! -e .git ]]; then
    unknown "this is not a Git checkout"
fi
shallow="$(git rev-parse --is-shallow-repository)"
if [[ "$shallow" == true ]]; then
    [[ "$for_build" == false ]] || unknown "this checkout has only part of the history"
    echo "next-version: a release needs the full history." >&2
    exit 3
fi
tags="$(git tag --list 'v*')"
latest="$(sed 's/^v//' <<< "$tags" | { grep -E "$pattern" || true; } | sort -V | tail -n 1)"
if [[ -z "$latest" ]]; then
    [[ "$for_build" == false ]] || unknown "this checkout has no release tags"
    echo "$base"
    exit 0
fi

# Rerunning an older build must not publish its code again as something newer.
if git merge-base --is-ancestor HEAD "refs/tags/v$latest"; then
    [[ "$for_build" == true ]] || exit 0
    changes="$(git status --porcelain --untracked-files=all)"
    if [[ -z "$changes" ]]; then
        git tag --list 'v*' --contains HEAD | sed 's/^v//' | grep -E "$pattern" | sort -V | sed -n 1p
        exit 0
    fi
    # Edited since that release, so this is no longer the released code.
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
