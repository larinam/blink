#!/bin/bash
# Print the build number for a version: 1.1.5 becomes 1001005. macOS and the App
# Store need a number that always rises, so deriving it leaves one version to manage.
set -euo pipefail
part='(0|[1-9][0-9]{0,2})'
if [[ $# -ne 1 || ! "$1" =~ ^$part\.$part\.$part$ ]]; then
    echo "build-number: expected major.minor.patch, with each part from 0 to 999." >&2
    exit 2
fi
echo "$((BASH_REMATCH[1] * 1000000 + BASH_REMATCH[2] * 1000 + BASH_REMATCH[3]))"
