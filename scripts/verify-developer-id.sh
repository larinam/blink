#!/bin/bash
set -euo pipefail

app="${1:?Expected Blink.app}"
requirement='anchor apple generic and identifier "com.wellkernel.blink" and certificate leaf[subject.OU] = "X6ZD3Q5WS4" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists'
codesign --verify --strict -R="$requirement" "$app"
signature="$(codesign -dvv "$app" 2>&1)"
[[ "$signature" == *"(runtime)"* && "$signature" == *"Timestamp="* ]] ||
    { echo "Missing hardened runtime or secure timestamp" >&2; exit 1; }

if [[ "${2:-}" != --before-submission ]]; then
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
    syspolicy_check distribution "$app"
fi
