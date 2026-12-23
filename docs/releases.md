# GitHub release downloads

The [CI workflow](../.github/workflows/ci.yml) and [numbered release workflow](../.github/workflows/release.yml) share a [protected signing job](../.github/workflows/notarize.yml). Owner pushes trigger Developer ID signing, Apple notarization and publication automatically after tests pass. Existing downloads retain their original signatures until replaced.

There are two channels:

| Channel | Produced by | GitHub release |
| --- | --- | --- |
| Development | A push to `main` that changes the app, its tests, packaging, tools, scripts or workflows | One rolling pre-release on the `development` tag, replaced by each new Development build and never marked Latest |
| Numbered | A pushed `v<version>` tag | A fixed release for that version, marked Latest; its assets are never replaced |

Pull requests run without signing credentials. A [documentation-only push](development.md#continuous-integration) starts no build. If an earlier app change failed before publication, rerun its workflow; a later documentation push does not retry it.

## Automatic signing

Configure the [GitHub environment](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) `blink-signing` without required reviewers. Disable administrator bypass and allow only branch `main` and tags matching `v*`. Keep these [signing secrets](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications) in that environment alone.

| Environment secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of a password-protected PKCS#12 containing just the Developer ID Application identity for team `X6ZD3Q5WS4` |
| `DEVELOPER_ID_P12_PASSWORD` | Password for that identity |
| `NOTARY_KEY_BASE64` | Base64 of the Developer-role App Store Connect team key (.p8) |
| `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` | IDs for that team key |

The signing job checks both the original actor and the actor requesting a rerun. Review workflow and script changes before pushing. Keep write access limited to trusted maintainers because changes on eligible refs can use signing secrets. Pull requests cannot trigger the signing job.

The read-only `xcode-27` signing job checks out the tested commit and builds the stamped app before the credential step. The step imports the certificate into a temporary keychain, signs with a secure timestamp and hardened runtime, then removes the keychain. It submits the signed app ZIP with `notarytool`, checks Apple's acceptance log against the submission ID and SHA-256, and staples the ticket to the app. It then builds the download with the license and [installation instructions](../Packaging/INSTALL.md). After extraction it checks the Developer ID, team, bundle identity, stapled ticket, Gatekeeper and `syspolicy_check`. Only the final files are uploaded as an artifact. A separate job with `contents: write` publishes that artifact without Apple credentials.

If signing fails or Apple takes longer than 45 minutes, the workflow stops before publication. Use the logged submission ID with `notarytool info` or `notarytool log` to investigate. A new signing attempt submits a new archive. If only publication fails, retry the failed job while the verified artifact is retained (seven days). Check the existing release first, especially after an interrupted upload.

## Development downloads

On a `main` push, **Test and build** compares the commit with the current `development` tag. App-affecting changes trigger automatic signing and publication after tests pass. Comparing with the last published Development build catches code from a superseded run.

Each Development build records its full source commit and channel in the app bundle and manifest. Its bundle version is `<build>.<run>.<attempt>`: the build number from `Packaging/Info.plist`, followed by the workflow run number and attempt. **About Blink** shows the bundle version, `Development`, and the short commit.

Published asset names include the bundle version and the first 12 characters of the source commit:

```text
Blink-<version>-development.<bundle-version>-<short-sha>-macos-arm64.zip
SHA256SUMS-development.<bundle-version>-<short-sha>.txt
build-info-development.<bundle-version>-<short-sha>.json
```

New assets are uploaded before the previous ones are removed, so the release retains a complete ZIP and matching checksum during an update. A rerun of an older workflow run never replaces a newer Development build.

## Numbered releases

**Pushing a new version tag on a commit from main authorizes public distribution.** This includes GitHub Releases, Homebrew and submission to the Mac App Store with automatic release after approval. Keep the Store description, privacy disclosures and screenshots current. Include user-facing changes in `Packaging/WhatsNew/<version>.txt` for custom Store release notes. Otherwise the release service uses public commit summaries since the previous Store version.

After the numbered release succeeds, the publisher's Mac dispatches the [sandboxed workflow](../.github/workflows/store.yml) for that tag and a fresh Store build number. The Mac verifies the artifact and signs, uploads and submits it separately. The Store signing identities and App Manager key stay off GitHub.

Before tagging, set `CFBundleShortVersionString` and `CFBundleVersion` in `Packaging/Info.plist` for the release, then commit and push. Choose an unused version; existing tags cannot be reused. The tag must exactly match the app version with a leading `v`:

```sh
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Packaging/Info.plist)"
git tag -a "v$version" -m "Blink $version preview"
git push origin "v$version"
```

The workflow checks the tag against the app version and selected commit, then runs the default tests. After notarization it confirms the tag still points to the tested commit and creates a release with the ZIP, `SHA256SUMS.txt` and `build-info.json`.

For **Actions → Release → Run workflow**, select the existing tag as the workflow ref and enter the same tag as input. Selecting `main` also works if it points to that tag's commit. The workflow never creates a missing tag or replaces an existing numbered release.

Check the recipient experience on the Development download of the same commit before tagging.

## Build a package locally

Local packaging produces ad hoc test ZIPs with `"notarized": false`. Neither publisher accepts them. Start from a clean working tree so the recorded revision matches the app. Run the [default tests](development.md#default-tests), then package the app.

```sh
swift test
scripts/package-release.sh                                         # numbered
scripts/package-release.sh --development 12.1 "$(git rev-parse HEAD)" # local Development example
```

CI supplies its own run number and attempt; `12.1` above is an illustrative local build ID. A numbered package writes:

```text
build/releases/v<version>/
  Blink-<version>-build.<build>-macos-arm64.zip
  SHA256SUMS.txt
  release-notes.md
  build-info.json
```

A Development package writes to `build/releases/development/`, using the unique ZIP and checksum names shown above; its local manifest remains `build-info.json`. An optional expected-version argument in numbered mode rejects a mismatch with `Packaging/Info.plist` before building.

Local test ZIPs use [local installation notes](../Packaging/INSTALL-local.md). The manifest records notarization status, channel, version, bundle version, source commit and asset names.

Packaging builds a fresh bundle in a temporary directory under `build/`, leaving `build/Blink.app` and the installed app untouched. It checks arm64 architecture and the ad-hoc signature, extracts the ZIP, verifies the extracted signature, executable permissions, executable bytes, build identity, license and instructions, then checks the archive checksum. It does not launch the app or access saved settings. The script refuses to overwrite an existing output directory; move a local package aside before packaging again.

## Check the recipient experience

Use a browser to download the ZIP and checksum. Verify the checksum, unzip the archive and run `scripts/verify-developer-id.sh /path/to/Blink.app` on macOS. Follow `INSTALL.md` on a suitable Mac, preferably a separate Mac or test account. Check that the quarantined app opens without a security exception, then verify onboarding, menu controls, About identity, Quit and a normal relaunch. Preserve quarantine throughout this check.

Investigate unexpected warnings using [Apple's first-launch guidance](https://support.apple.com/en-us/102445). Preserve the download and error details.

Record the version/build, source commit, and exact downloaded checksum with the [verification evidence](verification.md#report-a-verification-run). Local ZIP round-trip checks are packaging evidence; they do not establish browser-download behavior, native UI acceptance, or the full working-day trial. Default tests also skip opt-in desktop checks.
