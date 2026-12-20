# @RELEASE_TITLE@

For **Apple silicon (M1 or later) and macOS @MINIMUM_MACOS@ or later**. No Xcode or Apple developer account is required.

@CHANNEL_NOTE@

Blink is signed with a Developer ID Application certificate and notarized by Apple. The notarization ticket is attached to the app. The ZIP and app bundle include the MIT license.

## Verify the download

Download `@ARCHIVE@` and `@CHECKSUM@` from the same GitHub release. In their folder, run

```sh
shasum -a 256 -c @CHECKSUM@
```

Check that the ZIP reports `OK` before opening it.

## Install and update

1. Unzip the download. Quit any running copy of Blink.
2. Move `Blink.app` to Applications or `~/Applications`, replacing any previous version.
3. Open Blink. macOS may ask you to confirm opening an app downloaded from the internet. If macOS cannot verify the developer or reports damage or malware, stop and [report the problem](https://github.com/larinam/blink/issues).
4. Complete setup and look for the eye icon in the menu bar. Enable launch at login only after moving Blink to its permanent location.

Repeat these steps for updates. Settings and today's counters are stored separately from the app.

The workflow checks the signature, stapled ticket and Gatekeeper assessment after extracting the final ZIP. See the [verification record](https://github.com/larinam/blink/blob/@SOURCE_REF@/docs/verification.md) for separate desktop and normal-use checks.
