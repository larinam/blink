# GitHub release downloads

**Every push to `main` that passes CI becomes a public release.** The [CI workflow](../.github/workflows/ci.yml) tests the commit, chooses its version, signs and notarizes the app in a [protected job](../.github/workflows/notarize.yml), then publishes a GitHub release marked Latest. Releases are fixed: their downloads are never replaced.

Pushing to `main` therefore authorizes public distribution:

| Destination | What happens |
| --- | --- |
| GitHub Releases | Published at the end of the CI run |
| Homebrew | The [tap](https://github.com/larinam/homebrew-tap) checks for a new release hourly, tests the install, then updates the cask |
| Mac App Store | The publisher's Mac submits the newest release once the previous Store version is live. Versions released in between are skipped. Apple reviews it before it goes out |

Changes limited to tests, scripts or workflows also produce a release. A [documentation-only push](development.md#continuous-integration) starts no build. Work on a branch, or batch commits into one push, to avoid a release. Pull requests run without signing credentials and never publish.

If several pushes arrive while a build is running, GitHub keeps only the newest waiting run, so one release can contain several pushes.

## Versions

[`scripts/next-version.sh`](../scripts/next-version.sh) adds one to the patch number of the highest `v<version>` tag. CI stamps it into the app, so `Packaging/Info.plist` needs no change for a normal release.

**The version is the only number to track.** GitHub, Homebrew and the Mac App Store all use it, and a released version always means one commit. macOS and the App Store also require a build number that keeps rising, so [`scripts/build-number.sh`](../scripts/build-number.sh) calculates one from the version: 1.1.5 becomes 1001005. Never set it separately. Each part of a version must stay below 1000.

Because the build number follows the version, Apple accepts each version only once. If Apple rejects an uploaded build, ship the fix as the next version.

Local builds use the first release that contains their commit, or the version they would get next. Run `git fetch --tags` first so the script knows the latest release. An edited checkout counts as new code. Without tags or full history the script warns and uses the version in `Packaging/Info.plist`.

To start a new minor or major series, set `CFBundleShortVersionString` in `Packaging/Info.plist` to a higher version, such as `1.2.0`, and push it. That build uses the exact version and later builds count up from it. Do not create version tags by hand: publishing creates the tag, and an existing one blocks that version.

**About Blink** shows the version and the short commit, such as “1.1.5 (1dcaa2c)”, or “local build” instead of the commit.

For custom Mac App Store release notes, set the version in `Packaging/Info.plist` and add `Packaging/WhatsNew/<version>.txt` in the same push. Otherwise the Store shows public commit summaries since the previous Store version. Keep the Store description, privacy disclosures and screenshots current.

## Automatic signing

Configure the [GitHub environment](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments) `blink-signing` without required reviewers. Disable administrator bypass and allow only branch `main`. Keep these [signing secrets](https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications) in that environment alone.

| Environment secret | Value |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Base64 of a password-protected PKCS#12 containing just the Developer ID Application identity for team `X6ZD3Q5WS4` |
| `DEVELOPER_ID_P12_PASSWORD` | Password for that identity |
| `NOTARY_KEY_BASE64` | Base64 of the Developer-role App Store Connect team key (.p8) |
| `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID` | IDs for that team key |

The signing job checks both the original actor and the actor requesting a rerun. Review workflow and script changes before pushing. Keep write access limited to trusted maintainers because changes on eligible refs can use signing secrets. Pull requests cannot trigger the signing job.

The read-only `xcode-27` signing job checks out the tested commit and builds the stamped app before the credential step. The step imports the certificate into a temporary keychain, signs with a secure timestamp and hardened runtime, then removes the keychain. It submits the signed app ZIP with `notarytool`, checks Apple's acceptance log against the submission ID and SHA-256, and staples the ticket to the app. It then builds the download with the license and [installation instructions](../Packaging/INSTALL.md). After extraction it checks the Developer ID, team, bundle identity, stapled ticket, Gatekeeper and `syspolicy_check`. Only the final files are uploaded as an artifact. A separate job with `contents: write` publishes that artifact without Apple credentials.

If signing fails or Apple takes longer than 45 minutes, the workflow stops before publication. Use the logged submission ID with `notarytool info` or `notarytool log` to investigate. A new signing attempt submits a new archive.

If only publication fails, retry the failed job while the verified artifact is retained (seven days). [`scripts/publish-release.sh`](../scripts/publish-release.sh) does nothing if the release is already public, and refuses a version that is taken or older than the newest release. In that case rerun the whole workflow: it chooses a new version, or stops if a newer release already contains the commit.

After publication the [sandboxed workflow](../.github/workflows/store.yml) builds the Store edition from the release tag and takes its version from that tag. The publisher's Mac starts it, verifies the artifact, then signs, uploads and submits it separately. The Store signing identities and App Manager key stay off GitHub.

## Build a package locally

Local packaging produces ad hoc test ZIPs with `"notarized": false`, which the publisher rejects. Start from a clean working tree so the recorded revision matches the app. Run the [default tests](development.md#default-tests), then package the app.

```sh
swift test
scripts/package-release.sh        # the version this code has or would get
scripts/package-release.sh 1.2.0  # illustrative version
```

A package writes:

```text
build/releases/v<version>/
  Blink-<version>-macos-arm64.zip
  SHA256SUMS.txt
  release-notes.md
  build-info.json
```

Local test ZIPs use [local installation notes](../Packaging/INSTALL-local.md). The manifest records notarization status, channel, version, source commit and asset names.

Packaging builds a fresh bundle in a temporary directory under `build/`, leaving `build/Blink.app` and the installed app untouched. It checks arm64 architecture and the ad-hoc signature, extracts the ZIP, verifies the extracted signature, executable permissions, executable bytes, build identity, license and instructions, then checks the archive checksum. It does not launch the app or access saved settings. The script refuses to overwrite an existing output directory; move a local package aside before packaging again.

## Check the recipient experience

Use a browser to download the ZIP and checksum. Verify the checksum, unzip the archive and run `scripts/verify-developer-id.sh /path/to/Blink.app` on macOS. Follow `INSTALL.md` on a suitable Mac, preferably a separate Mac or test account. Check that the quarantined app opens without a security exception, then verify onboarding, menu controls, About identity, Quit and a normal relaunch. Preserve quarantine throughout this check.

Investigate unexpected warnings using [Apple's first-launch guidance](https://support.apple.com/en-us/102445). Preserve the download and error details.

Record the version, source commit, and exact downloaded checksum with the [verification evidence](verification.md#report-a-verification-run). Local ZIP round-trip checks are packaging evidence; they do not establish browser-download behavior, native UI acceptance, or the full working-day trial. Default tests also skip opt-in desktop checks.
