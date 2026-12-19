#!/usr/bin/env python3
from __future__ import annotations

import datetime
import hashlib
import importlib.util
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOL_PATH = Path(__file__).parent / "provisioning_profile.py"
_spec = importlib.util.spec_from_file_location("provisioning_profile", TOOL_PATH)
assert _spec is not None and _spec.loader is not None
tool = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(tool)

NOW = datetime.datetime(2026, 11, 8)
CERTIFICATE = b"a certificate"
CERTIFICATE_SHA1 = hashlib.sha1(CERTIFICATE).hexdigest().upper()
OTHER_SHA1 = hashlib.sha1(b"another certificate").hexdigest().upper()
DEVICE = "00006050-001420D40AF9401C"


def profile(*, distribution: bool = False, **changes: object) -> dict:
    """A profile as the portal makes one for Markneat, after `changes`."""
    bundle_id = "com.afollestad.markneat" if distribution else "com.afollestad.markneat.debug"
    entitlements = {
        "com.apple.application-identifier": f"TEAM123456.{bundle_id}",
        "com.apple.developer.team-identifier": "TEAM123456",
        "com.apple.developer.icloud-container-identifiers": ["iCloud.com.afollestad.markneat"],
        "com.apple.developer.icloud-services": "*",
        "com.apple.developer.aps-environment": "production" if distribution else "development",
        "com.apple.developer.icloud-container-environment": "Production" if distribution else ["Production", "Development"],
        "com.apple.security.application-groups": [f"group.{bundle_id}", "TEAM123456.*"],
    }
    entitlements.update(changes.pop("entitlements", {}))  # type: ignore[arg-type]
    result: dict = {
        "Name": "Markneat",
        "Platform": ["OSX"],
        "TeamIdentifier": ["TEAM123456"],
        "ExpirationDate": NOW + datetime.timedelta(days=365),
        "DeveloperCertificates": [CERTIFICATE],
        "Entitlements": entitlements,
    }
    if distribution:
        result["ProvisionsAllDevices"] = True
    else:
        result["ProvisionedDevices"] = [DEVICE]
    result.update(changes)
    return result


def signed(content: dict, directory: Path) -> Path:
    """`content` in a CMS envelope, as the portal delivers a profile, signed by a throwaway certificate."""
    key, certificate = directory / "key.pem", directory / "certificate.pem"
    subprocess.run(
        ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", certificate, "-days", "1",
         "-subj", "/CN=Fixture"],
        check=True,
        capture_output=True,
    )
    source, path = directory / "content.plist", directory / "fixture.provisionprofile"
    source.write_bytes(plistlib.dumps(content))
    subprocess.run(
        ["openssl", "smime", "-sign", "-in", source, "-signer", certificate, "-inkey", key, "-outform", "DER", "-nodetach",
         "-binary", "-out", path],
        check=True,
        capture_output=True,
    )
    return path


class ProblemsTests(unittest.TestCase):
    def check(self, content: dict, *, distribution: bool = False, min_days: int = 0) -> list[str]:
        return tool.problems(
            content,
            bundle_id="com.afollestad.markneat" if distribution else "com.afollestad.markneat.debug",
            certificate=CERTIFICATE_SHA1,
            now=NOW,
            device=None if distribution else DEVICE,
            distribution=distribution,
            min_days=min_days,
        )

    def test_the_portals_profiles_pass(self) -> None:
        self.assertEqual(self.check(profile()), [])
        self.assertEqual(self.check(profile(distribution=True), distribution=True), [])

    def test_a_profile_without_the_container_names_the_fix(self) -> None:
        found = self.check(profile(entitlements={"com.apple.developer.icloud-container-identifiers": []}))

        self.assertEqual(len(found), 1)
        self.assertIn("assign it under iCloud", found[0])

    def test_a_profile_without_app_groups_names_the_fix(self) -> None:
        found = self.check(profile(entitlements={"com.apple.security.application-groups": ["group.com.afollestad.markneat.debug"]}))

        self.assertEqual(len(found), 1)
        self.assertIn("enable App Groups", found[0])

    def test_a_development_profile_cant_sign_a_release(self) -> None:
        found = self.check(profile(entitlements={"com.apple.application-identifier": "TEAM123456.com.afollestad.markneat"}),
                           distribution=True)

        self.assertTrue(any("development profile" in problem for problem in found), found)
        self.assertTrue(any("push environment is development" in problem for problem in found), found)

    def test_the_signing_certificate_device_and_expiry_must_fit(self) -> None:
        found = self.check(profile(
            DeveloperCertificates=[b"another certificate"],
            ProvisionedDevices=["another Mac"],
            ExpirationDate=NOW + datetime.timedelta(days=10),
        ), min_days=30)

        self.assertEqual(len(found), 3, found)

    def test_an_expired_profile_says_so(self) -> None:
        found = self.check(profile(ExpirationDate=NOW - datetime.timedelta(days=1)), min_days=30)

        self.assertEqual(len(found), 1, found)
        self.assertIn("it expired", found[0])

    def test_every_template_entitlement_is_one_the_profile_check_confirms(self) -> None:
        for template in (Path(__file__).parents[2] / "Config" / "Entitlements").glob("*.entitlements"):
            with self.subTest(template=template.name):
                keys = set(plistlib.loads(template.read_bytes()))
                self.assertLessEqual(keys, tool.CHECKED_ENTITLEMENTS)

    def test_the_app_and_its_entitlements_name_the_checked_container(self) -> None:
        root = Path(__file__).parents[2]
        swift = (root / "Sources" / "MarkneatKit" / "Sync" / "SyncAvailability.swift").read_text()

        self.assertIn(f'containerIdentifier = "{tool.CONTAINER}"', swift)
        for template in (root / "Config" / "Entitlements").glob("*.entitlements"):
            with self.subTest(template=template.name):
                containers = plistlib.loads(template.read_bytes())["com.apple.developer.icloud-container-identifiers"]
                self.assertEqual(containers, [tool.CONTAINER])

    def test_the_identity_the_profile_was_made_for_signs_whichever_comes_first(self) -> None:
        options = {"bundle_id": "com.afollestad.markneat.debug", "now": NOW, "device": DEVICE}

        self.assertEqual(tool.fitting(profile(), [OTHER_SHA1, CERTIFICATE_SHA1], **options), (CERTIFICATE_SHA1, []))
        # When none can sign, the one the profile includes says why, rather than one it doesn't.
        certificate, found = tool.fitting(profile(ProvisionedDevices=["another Mac"]), [OTHER_SHA1, CERTIFICATE_SHA1], **options)
        self.assertEqual(certificate, CERTIFICATE_SHA1)
        self.assertEqual(len(found), 1, found)
        self.assertIn("doesn't list this Mac", found[0])
        certificate, found = tool.fitting(profile(), [OTHER_SHA1], **options)
        self.assertEqual(certificate, OTHER_SHA1)
        self.assertIn("doesn't include the signing certificate", found[0])

    def test_signed_entitlements_add_the_identifiers_the_profile_grants(self) -> None:
        template = {"com.apple.developer.aps-environment": "development"}

        entitlements = tool.signed_entitlements(profile(), template)

        self.assertEqual(entitlements["com.apple.application-identifier"], "TEAM123456.com.afollestad.markneat.debug")
        self.assertEqual(entitlements["com.apple.developer.team-identifier"], "TEAM123456")
        self.assertEqual(entitlements["com.apple.developer.aps-environment"], "development")
        self.assertEqual(entitlements["com.apple.security.application-groups"], ["TEAM123456.com.afollestad.markneat.debug"])


class CommandTests(unittest.TestCase):
    def run_tool(self, *arguments: object) -> subprocess.CompletedProcess[str]:
        return subprocess.run([sys.executable, "-I", str(TOOL_PATH), *map(str, arguments)], capture_output=True, text=True,
                              check=False)

    def test_check_reads_a_profiles_envelope(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            good = signed(profile(ExpirationDate=datetime.datetime(2100, 1, 1)), Path(directory))
            arguments = ["check", good, "--bundle-id", "com.afollestad.markneat.debug", "--certificate", CERTIFICATE_SHA1,
                         "--device", DEVICE]

            passed = self.run_tool(*arguments[:2], "--certificate", OTHER_SHA1, *arguments[2:])
            self.assertEqual(passed.returncode, 0, passed.stderr)
            self.assertEqual(passed.stdout.strip(), CERTIFICATE_SHA1)
            refused = self.run_tool(*arguments[:-1], "another Mac")
            self.assertNotEqual(refused.returncode, 0)
            self.assertIn("doesn't list this Mac", refused.stderr)

    def test_find_picks_a_usable_profile_and_entitlements_fill_the_identifiers(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory) / "Profiles"
            folder.mkdir()
            good = signed(profile(ExpirationDate=datetime.datetime(2100, 1, 1)), Path(directory))
            good.rename(folder / "good.provisionprofile")
            (folder / "broken.mobileprovision").write_bytes(b"not a profile")

            found = self.run_tool("find", folder, "--bundle-id", "com.afollestad.markneat.debug", "--certificate", OTHER_SHA1,
                                  "--certificate", CERTIFICATE_SHA1, "--device", DEVICE)
            template, output = Path(directory) / "template.plist", Path(directory) / "out.plist"
            template.write_bytes(plistlib.dumps({"com.apple.developer.aps-environment": "development"}))
            filled = self.run_tool("entitlements", folder / "good.provisionprofile", template, output)

            self.assertEqual(found.stdout.strip(), f"{CERTIFICATE_SHA1}\t{folder / 'good.provisionprofile'}")
            self.assertEqual(found.stderr, "")
            self.assertEqual(filled.returncode, 0, filled.stderr)
            self.assertEqual(plistlib.loads(output.read_bytes())["com.apple.developer.team-identifier"], "TEAM123456")


class FindExplainsTests(unittest.TestCase):
    def test_find_says_why_this_apps_profiles_cant_be_used_and_ignores_others(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory) / "Profiles"
            folder.mkdir()
            expired = signed(profile(ExpirationDate=datetime.datetime(2000, 1, 1)), Path(directory))
            expired.rename(folder / "expired.provisionprofile")
            other = signed(profile(entitlements={"com.apple.application-identifier": "TEAM123456.com.example.other"}),
                           Path(directory))
            other.rename(folder / "other.provisionprofile")

            found = subprocess.run([sys.executable, "-I", str(TOOL_PATH), "find", folder, "--bundle-id",
                                    "com.afollestad.markneat.debug", "--certificate", CERTIFICATE_SHA1, "--device", DEVICE],
                                   capture_output=True, text=True, check=False)

            self.assertEqual(found.returncode, 1)
            self.assertIn("expired.provisionprofile: it expired", found.stderr)
            self.assertNotIn("other.provisionprofile", found.stderr)


class VerifyAppTests(unittest.TestCase):
    """`verify-release-app.sh` holds a release to exactly the template's entitlements plus its profile's identifiers."""

    TEMPLATE = plistlib.loads((Path(__file__).parents[2] / "Config" / "Entitlements" / "Markneat.entitlements").read_bytes())
    EXTENSIONS = tool.extension_entitlements(Path(__file__).parents[2] / "Config" / "Extensions")

    def make_app(self, directory: Path, *, extra: dict | None = None, without: str | None = None,
                 helper_entitlements: dict | None = None, profile_changes: dict | None = None,
                 extensions: dict[str, dict] | None = None) -> Path:
        """A bundle signed ad hoc as the release build signs it, around a stand-in executable."""
        app = directory / "Markneat.app"
        macos = app / "Contents" / "MacOS"
        macos.mkdir(parents=True)
        (app / "Contents" / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleExecutable": "Markneat",
            "CFBundleIdentifier": "com.afollestad.markneat",
            "CFBundlePackageType": "APPL",
        }))
        embedded = profile(distribution=True, **(profile_changes or {}))
        signed(embedded, directory).rename(app / "Contents" / "embedded.provisionprofile")
        (macos / "Markneat").write_bytes(Path("/bin/ls").read_bytes())
        (macos / "Markneat").chmod(0o755)
        if helper_entitlements is not None:
            (macos / "MarkneatHelper").write_bytes(Path("/bin/cat").read_bytes())
            (macos / "MarkneatHelper").chmod(0o755)
            self.codesign(macos / "MarkneatHelper", helper_entitlements, directory)
        entitlements = {**tool.signed_entitlements(embedded, self.TEMPLATE), **(extra or {})}
        entitlements.pop(without or "", None)
        # Inside out, as the build signs: the app's signature seals its extensions'.
        for name, extension in (self.EXTENSIONS if extensions is None else extensions).items():
            appex = app / "Contents" / "PlugIns" / f"{name}.appex"
            (appex / "Contents" / "MacOS").mkdir(parents=True)
            (appex / "Contents" / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleExecutable": name,
                "CFBundleIdentifier": f"com.afollestad.markneat.{name.lower()}",
                "CFBundlePackageType": "XPC!",
            }))
            (appex / "Contents" / "MacOS" / name).write_bytes(Path("/bin/cat").read_bytes())
            (appex / "Contents" / "MacOS" / name).chmod(0o755)
            self.codesign(appex, tool.shared_entitlements(extension, entitlements), directory)
        self.codesign(app, entitlements, directory)
        return app

    def codesign(self, path: Path, entitlements: dict, directory: Path) -> None:
        plist = directory / f"{path.name}.entitlements"
        plist.write_bytes(plistlib.dumps(entitlements))
        subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements", plist, path], check=True, capture_output=True)

    def verify(self, app: Path, team: str = "TEAM123456", certificate: str = CERTIFICATE_SHA1) -> list[str]:
        # An ad hoc signature has no certificate to read, so the one the profile names stands in for it.
        with mock.patch.object(tool, "leaf_certificate", return_value=certificate), \
                mock.patch.object(tool, "utc_now", return_value=NOW):
            return tool.verify_app(app, expected_team=team, template=self.TEMPLATE, extensions=self.EXTENSIONS, min_days=30)

    def test_a_release_signed_with_the_template_and_its_profile_passes(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            self.assertEqual(self.verify(self.make_app(Path(directory))), [])

    def test_an_entitlement_beyond_the_template_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            found = self.verify(self.make_app(Path(directory), extra={"com.apple.security.get-task-allow": True}))

            self.assertEqual(len(found), 1, found)
            self.assertIn("get-task-allow", found[0])

    def test_a_changed_template_entitlement_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            found = self.verify(self.make_app(Path(directory), extra={"com.apple.developer.aps-environment": "development"}))

            self.assertEqual(len(found), 1, found)
            self.assertIn("'com.apple.developer.aps-environment': 'development'", found[0])

    def test_a_missing_template_entitlement_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            found = self.verify(self.make_app(Path(directory), without="com.apple.developer.aps-environment"))

            self.assertEqual(len(found), 1, found)
            self.assertIn("expected exactly", found[0])

    def test_a_profile_expiring_within_30_days_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            app = self.make_app(Path(directory), profile_changes={"ExpirationDate": NOW + datetime.timedelta(days=10)})

            found = self.verify(app)

            self.assertEqual(len(found), 1, found)
            self.assertIn("within 30 days", found[0])

    def test_a_helper_with_entitlements_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            app = self.make_app(Path(directory), helper_entitlements={"com.apple.security.get-task-allow": True})

            self.assertEqual(self.verify(app), ["MarkneatHelper has entitlements; helpers get none"])

    def test_the_extensions_are_sandboxed_and_reach_no_network(self) -> None:
        self.assertTrue(self.EXTENSIONS)
        for name, entitlements in self.EXTENSIONS.items():
            with self.subTest(extension=name):
                # An app extension must be sandboxed, and a preview must never load anything from the web.
                self.assertIs(entitlements.get("com.apple.security.app-sandbox"), True)
                self.assertFalse([key for key in entitlements if ".network." in key])

    def test_an_extension_signed_with_other_entitlements_fails(self) -> None:
        name = next(iter(self.EXTENSIONS))
        for changed in ({**self.EXTENSIONS[name], "com.apple.security.network.client": True}, {}):
            with self.subTest(entitlements=changed), tempfile.TemporaryDirectory() as directory:
                found = self.verify(self.make_app(Path(directory), extensions={**self.EXTENSIONS, name: changed}))

                self.assertEqual(len(found), 1, found)
                self.assertIn(f"{name}.appex's entitlements are", found[0])

    def test_the_widgets_share_exactly_the_apps_group(self) -> None:
        widgets = self.EXTENSIONS["MarkneatWidgetsExtension"]
        self.assertEqual(widgets.get(tool.APP_GROUPS), [])
        without = {key: value for key, value in widgets.items() if key != tool.APP_GROUPS}
        for changed in (without, {**widgets, tool.APP_GROUPS: ["TEAM123456.com.afollestad.other"]}):
            with self.subTest(entitlements=changed), tempfile.TemporaryDirectory() as directory:
                found = self.verify(self.make_app(Path(directory), extensions={**self.EXTENSIONS, "MarkneatWidgetsExtension": changed}))

                self.assertEqual(len(found), 1, found)
                self.assertIn("TEAM123456.com.afollestad.markneat", found[0])

    def test_a_missing_or_unknown_extension_fails(self) -> None:
        name = next(iter(self.EXTENSIONS))
        with tempfile.TemporaryDirectory() as directory:
            without = {key: value for key, value in self.EXTENSIONS.items() if key != name}
            self.assertEqual(self.verify(self.make_app(Path(directory), extensions=without)), [f"the app carries no {name}.appex"])
        with tempfile.TemporaryDirectory() as directory:
            found = self.verify(self.make_app(Path(directory), extensions={**self.EXTENSIONS, "Other": {}}))
            self.assertEqual(found, ["Other.appex has no entitlements file to be checked against"])

    def test_a_release_signed_by_a_certificate_its_profile_lacks_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            found = self.verify(self.make_app(Path(directory)), certificate=OTHER_SHA1)

            self.assertEqual(len(found), 1, found)
            self.assertIn("doesn't include the signing certificate", found[0])

    def test_another_teams_profile_fails(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            found = self.verify(self.make_app(Path(directory)), team="OTHER12345")

            self.assertEqual(found, ["its profile is for team TEAM123456, not OTHER12345"])

    def test_the_command_refuses_an_app_without_a_profile(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            app = self.make_app(Path(directory))
            (app / "Contents" / "embedded.provisionprofile").unlink()
            config = Path(__file__).parents[2] / "Config"

            result = subprocess.run([sys.executable, "-I", str(TOOL_PATH), "verify-app", app, "--team", "TEAM123456",
                                     "--template", config / "Entitlements" / "Markneat.entitlements",
                                     "--extensions", config / "Extensions"], capture_output=True, text=True, check=False)

            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr, "error: the app embeds no provisioning profile\n")


if __name__ == "__main__":
    unittest.main()
