#!/bin/bash
# Called only by the protected packaging step. Never print credential material.
set +x
set -euo pipefail
umask 077
app="${1:?Expected Blink.app}"
: "${DEVELOPER_ID_P12_BASE64:?Missing Developer ID identity}"
: "${DEVELOPER_ID_P12_PASSWORD:?Missing Developer ID password}"
: "${NOTARY_KEY_BASE64:?Missing notary key}"
: "${NOTARY_KEY_ID:?Missing notary key ID}"
: "${NOTARY_ISSUER_ID:?Missing notary issuer}"
work="$(mktemp -d "${RUNNER_TEMP:?Missing runner temp directory}/blink-signing.XXXXXX")"
keychain="$work/blink.keychain-db"
cleanup() {
    if [[ -e "$keychain" ]]; then security delete-keychain "$keychain"; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
printf '%s' "$DEVELOPER_ID_P12_BASE64" | base64 -D > "$work/identity.p12"
printf '%s' "$NOTARY_KEY_BASE64" | base64 -D > "$work/notary.p8"
unset DEVELOPER_ID_P12_BASE64 NOTARY_KEY_BASE64
password="$(openssl rand -hex 32)"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 900 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/identity.p12" -k "$keychain" -f pkcs12 -P "$DEVELOPER_ID_P12_PASSWORD" \
    -T /usr/bin/codesign -x >/dev/null
unset DEVELOPER_ID_P12_PASSWORD
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
unset password
identity="$(security find-identity -v -p codesigning "$keychain" |
    awk '/"Developer ID Application: .*\(X6ZD3Q5WS4\)"/ {print $2}')"
[[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] ||
    { echo "Expected exactly one valid Blink Developer ID Application identity" >&2; exit 1; }
codesign --force --keychain "$keychain" --sign "$identity" --options runtime --timestamp "$app"
security delete-keychain "$keychain"
scripts/verify-developer-id.sh "$app" --before-submission

archive="$work/submission.zip"
ditto -c -k --keepParent "$app" "$archive"
digest="$(shasum -a 256 "$archive" | awk '{print $1}')"
notary() {
    xcrun notarytool "$@" --key "$work/notary.p8" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
}
id="$(notary submit "$archive" --output-format json | jq -er '.id | select(test("^[a-fA-F0-9-]{36}$"))')"
echo "Apple notarization submission $id"
notary wait "$id" --timeout 45m --output-format json > "$work/status.json"
jq -e '.status == "Accepted"' "$work/status.json" >/dev/null ||
    { echo "Apple did not accept submission $id" >&2; exit 1; }
notary log "$id" | jq -e --arg id "$id" --arg digest "$digest" \
    '.jobId == $id and .status == "Accepted" and .sha256 == $digest' >/dev/null ||
    { echo "Apple acceptance log does not match the submission" >&2; exit 1; }
xcrun stapler staple "$app"
