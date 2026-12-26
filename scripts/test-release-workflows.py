#!/usr/bin/env python3
"""Offline regression checks for automatic versions, signing and publication."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
SHA = "a" * 40
OTHER_SHA = "b" * 40


class Notarization(unittest.TestCase):
    """Run the real submission script with local doubles for Keychain and Apple."""
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="blink-notary-test-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        (self.root / "scripts").mkdir()
        (self.root / "Blink.app").mkdir()
        self.command("security", """
case "$1" in
    create-keychain) touch "$4" ;;
    find-identity) echo '1) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Developer ID Application: Fixture (X6ZD3Q5WS4)"' ;;
    delete-keychain) rm "$2" ;;
esac
""")
        self.command("codesign", "exit 0")
        self.command("base64", "cat")
        self.command("ditto", 'echo "fixture" > "$5"')
        self.command("scripts/verify-developer-id.sh", '[[ "$2" == --before-submission ]]')
        self.command("xcrun", """
echo "$1 $2" >> calls
case "$1 $2" in
    "notarytool submit")
        shasum -a 256 "$3" | cut -d ' ' -f 1 > digest
        echo '{"id":"12345678-1234-1234-1234-123456789012"}' ;;
    "notarytool wait")
        [[ "$FAIL" != timeout ]] || exit 1
        if [[ "$FAIL" == reject ]]; then echo '{"status":"Invalid"}'; else echo '{"status":"Accepted"}'; fi ;;
    "notarytool log")
        id="$3"
        digest="$(cat digest)"
        if [[ "$FAIL" == hash ]]; then digest=wrong; fi
        if [[ "$FAIL" == job ]]; then id=wrong; fi
        jq -n --arg id "$id" --arg digest "$digest" '{jobId:$id,sha256:$digest,status:"Accepted"}' ;;
    "stapler staple") [[ "$FAIL" != staple ]] ;;
    *) exit 2 ;;
esac
""")

    def command(self, name, script):
        path = (self.root if "/" in name else self.bin) / name
        path.write_text("#!/bin/bash\nset -eu\n" + script + "\n")
        path.chmod(0o755)

    def submit(self, failure=""):
        env = dict(PATH=f"{self.bin}:{os.environ['PATH']}", FAIL=failure, RUNNER_TEMP=str(self.root),
                   DEVELOPER_ID_P12_BASE64="fixture", DEVELOPER_ID_P12_PASSWORD="fixture",
                   NOTARY_KEY_BASE64="fixture", NOTARY_KEY_ID="fixture", NOTARY_ISSUER_ID="fixture")
        if failure == "credentials":
            del env["NOTARY_KEY_BASE64"]
        calls = self.root / "calls"
        calls.write_text("")
        result = subprocess.run([str(ROOT / "scripts/notarize.sh"), "Blink.app"], env=env, cwd=self.root,
                                capture_output=True, text=True)
        self.assertEqual(list(self.root.glob("blink-signing.*")), [])
        self.assertEqual(result.returncode == 0, not failure, result.stderr)
        return calls.read_text().splitlines()

    def test_only_matching_acceptance_can_staple(self):
        self.assertEqual(self.submit(), ["notarytool submit", "notarytool wait", "notarytool log", "stapler staple"])
        for failure in ("credentials", "timeout", "reject", "hash", "job"):
            with self.subTest(failure=failure):
                self.assertNotIn("stapler staple", self.submit(failure))
        self.assertIn("stapler staple", self.submit("staple"))


class NextVersion(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="blink-version-test-")
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "release-test@example.invalid")
        self.git("config", "user.name", "Release fixture")
        self.git("config", "core.hooksPath", "/dev/null")
        self.git("config", "commit.gpgSign", "false")
        for name in ("scripts", "Packaging"):
            (self.repo / name).mkdir()
        shutil.copyfile(ROOT / "scripts/next-version.sh", self.repo / "scripts/next-version.sh")
        self.first = self.commit("1.1.2")

    def git(self, *args):
        return subprocess.check_output(["git", "-C", str(self.repo), *args], text=True).strip()

    def commit(self, version):
        with (self.repo / "Packaging/Info.plist").open("wb") as plist:
            plistlib.dump({"CFBundleShortVersionString": version}, plist)
        self.git("add", "--all")
        self.git("commit", "-qm", "fixture", "--allow-empty")
        return self.git("rev-parse", "HEAD")

    def run_script(self, *args, **env):
        return subprocess.run(["bash", str(self.repo / "scripts/next-version.sh"), *args], env={**os.environ, **env},
                              capture_output=True, text=True)

    def next(self, *args):
        result = self.run_script(*args)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def test_first_release_uses_the_app_version(self):
        self.git("tag", "development")
        self.assertEqual(self.next(), "1.1.2")

    def test_each_later_build_gets_the_next_patch(self):
        self.git("tag", "-a", "v1.1.2", "-m", "annotated")
        for expected in ("1.1.3", "1.1.4"):
            self.commit("1.1.2")
            self.assertEqual(self.next(), expected)
            self.git("tag", "v" + expected)

    def test_versions_are_compared_as_numbers(self):
        for tag in ("v1.1.9", "v1.1.10", "v1.1.11-beta", "vnext"):
            self.git("tag", tag)
        self.commit("1.1.2")
        self.assertEqual(self.next(), "1.1.11")

    def test_raising_the_app_version_starts_a_new_series(self):
        self.git("tag", "v1.1.12")
        self.commit("1.2.0")
        self.assertEqual(self.next(), "1.2.0")
        self.git("tag", "v1.2.0")
        self.commit("1.2.0")
        self.assertEqual(self.next(), "1.2.1")

    def test_rerun_of_released_or_older_code_is_not_released_again(self):
        self.commit("1.1.2")
        self.git("tag", "v1.1.3")
        self.assertEqual(self.next(), "")
        self.git("checkout", "-q", self.first)
        self.assertEqual(self.next(), "")

    def test_builds_use_the_version_their_code_has_or_would_get(self):
        self.assertEqual(self.next("--for-build"), "1.1.2")
        self.git("tag", "v1.1.2")
        second = self.commit("1.1.2")
        self.assertEqual(self.next("--for-build"), "1.1.3")
        self.git("tag", "v1.1.3")
        self.commit("1.1.2")
        self.git("tag", "v1.1.10")
        # Released code keeps its own version, however many releases follow it.
        for commit, expected in ((self.first, "1.1.2"), (second, "1.1.3")):
            self.git("checkout", "-q", commit)
            self.assertEqual(self.next("--for-build"), expected)
        # Once edited it is no longer that release, even if Git is set to hide new files.
        self.git("config", "status.showUntrackedFiles", "no")
        (self.repo / "new.swift").write_text("")
        self.assertEqual(self.next("--for-build"), "1.1.11")
        self.assertEqual(self.next(), "")

    def test_source_without_its_history_uses_the_app_version(self):
        self.git("tag", "v1.1.9")
        copy = self.repo / "copy"
        for name in ("scripts", "Packaging"):
            shutil.copytree(self.repo / name, copy / name)
        result = subprocess.run(["bash", str(copy / "scripts/next-version.sh"), "--for-build"],
                                capture_output=True, text=True)
        self.assertEqual((result.returncode, result.stdout), (0, "1.1.2\n"), result.stderr)

    def test_partial_history_never_guesses(self):
        self.git("tag", "v1.1.2")
        self.commit("1.1.2")
        shallow = self.repo / "shallow"
        subprocess.run(["git", "clone", "-q", "--depth", "1", f"file://{self.repo}", str(shallow)], check=True)
        script = ["bash", str(shallow / "scripts/next-version.sh")]
        release = subprocess.run(script, capture_output=True, text=True)
        self.assertEqual((release.returncode, release.stdout), (3, ""))
        build = subprocess.run([*script, "--for-build"], capture_output=True, text=True)
        self.assertEqual((build.returncode, build.stdout), (0, "1.1.2\n"))
        self.assertIn("only part of the history", build.stderr)

    def test_unreadable_repository_stops_the_build(self):
        (self.repo / ".git/config").write_text("[broken")
        for args in ((), ("--for-build",)):
            with self.subTest(args=args):
                result = self.run_script(*args)
                self.assertEqual((result.returncode, result.stdout), (128, ""))

    def test_unknown_options_are_rejected(self):
        self.assertEqual(self.run_script("--build").returncode, 2)

    def test_git_errors_stop_the_build(self):
        self.git("tag", "v1.1.2")
        self.commit("1.1.2")
        fake = self.repo / "bin/git"
        fake.parent.mkdir()
        fake.write_text("#!/bin/sh\ncase \"$1\" in tag) echo v1.1.2 ;; *) exit 128 ;; esac\n")
        fake.chmod(0o755)
        result = self.run_script(PATH=f"{fake.parent}:{os.environ['PATH']}")
        self.assertEqual((result.returncode, result.stdout), (128, ""))


class BuildNumber(unittest.TestCase):
    def number(self, *args):
        result = subprocess.run([str(ROOT / "scripts/build-number.sh"), *args], capture_output=True, text=True)
        return int(result.stdout) if result.returncode == 0 else None

    def test_rises_with_every_version_and_above_earlier_counters(self):
        versions = ["1.1.4", "1.1.5", "1.1.10", "1.1.999", "1.2.0", "1.10.0", "2.0.0"]
        numbers = [self.number(version) for version in versions]
        self.assertEqual(numbers[1], 1001005)
        self.assertEqual(numbers, sorted(set(numbers)))
        # GitHub had reached 19 and the App Store 6 when separate counters ended.
        self.assertGreater(numbers[0], 19)

    def test_rejects_versions_that_could_collide(self):
        for args in ([], [""], ["1.1"], ["1.1.1000"], ["1.01.2"], ["v1.1.2"], ["1.1.2-beta"], ["1.1.2", "7"]):
            with self.subTest(args=args):
                self.assertIsNone(self.number(*args))

    def test_nothing_else_supplies_a_build_number(self):
        with (ROOT / "Packaging/Info.plist").open("rb") as plist:
            self.assertNotIn("CFBundleVersion", plistlib.load(plist))
        for workflow in (ROOT / ".github/workflows").glob("*.yml"):
            self.assertNotRegex(workflow.read_text(), r"(?i)run_number|inputs\.build|BUNDLE_VERSION", workflow.name)


class WorkflowTriggers(unittest.TestCase):
    """A pattern that is too broad would silently stop app changes from building."""
    def ignored(self, path, patterns):
        # GitHub globs: * stays within one directory, ** crosses them.
        globs = [re.escape(p).replace(r"\*\*", ".*").replace(r"\*", "[^/]*") for p in patterns]
        return any(re.fullmatch(glob, path) for glob in globs)

    def test_only_documentation_skips_builds(self):
        lists = []
        for workflow in ["ci.yml", "store.yml"]:
            text = (ROOT / ".github/workflows" / workflow).read_text()
            blocks = re.findall(r"^    paths-ignore:\n((?:      - .+\n)+)", text, re.MULTILINE)
            self.assertEqual(len(blocks), 2, f"{workflow} must filter pull_request and push")
            lists += [re.findall(r"- '(.+)'", block) for block in blocks]
        self.assertTrue(all(patterns == lists[0] for patterns in lists))
        for path in ["README.md", "docs/releases.md", "docs/images/blink-menu.jpg", ".github/ISSUE_TEMPLATE/config.yml"]:
            self.assertTrue(self.ignored(path, lists[0]), path)
        for path in ["Sources/Blink/App.swift", "Tests/BlinkCoreTests/New.swift", "Tools/make-icon.swift",
                     "Packaging/INSTALL.md", "Packaging/WhatsNew/1.2.0.txt", "scripts/build.sh", "Package.swift",
                     "Package.resolved", "LICENSE", ".github/workflows/ci.yml", "unknown.file"]:
            self.assertFalse(self.ignored(path, lists[0]), path)


class Publication(unittest.TestCase):
    """Run the real publisher against a local gh double."""
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="blink-publish-test-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.package = self.root / "package"
        self.package.mkdir()
        self.archive = "Blink-1.1.3-macos-arm64.zip"
        self.info = {"channel": "release", "notarized": True, "version": "1.1.3",
                     "source_revision": SHA, "archive": self.archive, "checksum": "SHA256SUMS.txt"}
        (self.package / self.archive).write_bytes(b"fixture")
        self.write_info()
        digest = hashlib.sha256(b"fixture").hexdigest()
        (self.package / "SHA256SUMS.txt").write_text(f"{digest}  {self.archive}\n")
        (self.package / "release-notes.md").write_text("Notes\n")
        gh = self.root / "bin/gh"
        gh.parent.mkdir()
        gh.write_text("""#!/bin/bash
echo "$*" >> "$CALLS"
case "$1 $2" in
    "api --paginate") [[ -z "$FAIL" ]] || exit 1; printf '%s' "$TAGS" ;;
    "release view") echo "$DRAFT" ;;
    "release create") ;;
    *) exit 2 ;;
esac
""")
        gh.chmod(0o755)

    def write_info(self, **changes):
        (self.package / "build-info.json").write_text(json.dumps({**self.info, **changes}))

    def publish(self, tags="1.1.2 " + OTHER_SHA + "\n", **env):
        calls = self.root / "calls"
        calls.write_text("")
        context = dict(PATH=f"{self.root / 'bin'}:{os.environ['PATH']}", CALLS=str(calls), TAGS=tags, FAIL="", DRAFT="false",
                       GH_TOKEN="offline-fixture", GITHUB_REPOSITORY="fixture/blink", GITHUB_SHA=SHA,
                       GITHUB_EVENT_NAME="push", GITHUB_REF="refs/heads/main")
        result = subprocess.run([str(ROOT / "scripts/publish-release.sh"), "1.1.3", str(self.package)],
                                env={**context, **env}, capture_output=True, text=True)
        return result.returncode, [c for c in calls.read_text().splitlines() if c.startswith("release create")], calls.read_text()

    def test_publishes_the_tested_commit_as_latest(self):
        for tags in ("", "1.1.2 " + OTHER_SHA + "\n"):
            code, created, _ = self.publish(tags)
            self.assertEqual((code, len(created)), (0, 1))
            self.assertIn(f"release create v1.1.3 {self.archive} SHA256SUMS.txt build-info.json", created[0])
            self.assertIn(f"--target {SHA} --latest", created[0])

    def test_retry_after_success_changes_nothing(self):
        self.assertEqual(self.publish(f"1.1.3 {SHA}\n")[:2], (0, []))
        code, created, _ = self.publish(f"1.1.3 {SHA}\n", DRAFT="true")
        self.assertNotEqual(code, 0)
        self.assertEqual(created, [])

    def test_never_reuses_a_version_or_moves_latest_back(self):
        for tags in (f"1.1.3 {OTHER_SHA}\n", f"1.1.2 {OTHER_SHA}\n1.1.10 {OTHER_SHA}\n", f"1.2.0 {OTHER_SHA}\n"):
            with self.subTest(tags=tags):
                code, created, _ = self.publish(tags)
                self.assertNotEqual(code, 0)
                self.assertEqual(created, [])

    def test_failed_tag_lookup_never_publishes(self):
        code, created, _ = self.publish(FAIL="1")
        self.assertNotEqual(code, 0)
        self.assertEqual(created, [])

    def test_wrong_context_never_calls_github(self):
        for env in ({"GITHUB_EVENT_NAME": "pull_request"}, {"GITHUB_REF": "refs/heads/other"}, {"GH_TOKEN": ""}):
            with self.subTest(env=env):
                code, _, calls = self.publish(**env)
                self.assertNotEqual(code, 0)
                self.assertEqual(calls, "")

    def test_unverified_package_never_calls_github(self):
        for change in ({"notarized": False}, {"notarized": "true"}, {"channel": "development"}, {"version": "1.1.4"},
                       {"source_revision": OTHER_SHA}, {"archive": "other.zip"},
                       {"archive": "Blink-1.1.3-build.18-macos-arm64.zip"}):
            with self.subTest(change=change):
                self.write_info(**change)
                code, _, calls = self.publish()
                self.assertNotEqual(code, 0)
                self.assertEqual(calls, "")
        self.write_info()
        (self.package / self.archive).write_bytes(b"changed")
        code, _, calls = self.publish()
        self.assertNotEqual(code, 0)
        self.assertEqual(calls, "")


if __name__ == "__main__":
    unittest.main()
