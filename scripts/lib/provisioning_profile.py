#!/usr/bin/env python3
"""Provisioning profiles for iCloud sync, as `scripts/build.sh` checks them.

macOS honors iCloud and push entitlements only when the embedded profile allows them, and refuses to launch an app
that claims one its profile doesn't, so every check here runs before signing rather than leaving it to a launch.

    check PROFILE --bundle-id ID --certificate SHA1 [--device UDID] [--distribution] [--min-days N]
    find DIRECTORY --bundle-id ID --certificate SHA1 --device UDID
    entitlements PROFILE TEMPLATE OUTPUT
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import plistlib
import subprocess
import sys
from pathlib import Path

CONTAINER = "iCloud.com.afollestad.markneat"
# The entitlements `problems` confirms a profile grants, besides the identifiers; a template entitlement outside these
# would pass the check and then stop the app launching (`provisioning_profile_tests.py` keeps them in step).
CHECKED_ENTITLEMENTS = {
    "com.apple.developer.icloud-container-identifiers",
    "com.apple.developer.icloud-services",
    "com.apple.developer.aps-environment",
    "com.apple.developer.icloud-container-environment",
}
APPLICATION_IDENTIFIER = "com.apple.application-identifier"
TEAM_IDENTIFIER = "com.apple.developer.team-identifier"
CONTAINERS = "com.apple.developer.icloud-container-identifiers"
SERVICES = "com.apple.developer.icloud-services"
PUSH = "com.apple.developer.aps-environment"


def decode(path: Path) -> dict:
    """The profile's property list, from its CMS envelope.

    Not `security cms -D`, which imports the signer's certificate into the login keychain, where the tests' throwaway
    certificates pile up until `trustd` stalls every app that reads the system's CAs. `-noverify` skips only the chain
    check, which `security cms -D` doesn't enforce either.
    """
    result = subprocess.run(["openssl", "smime", "-verify", "-noverify", "-inform", "DER", "-in", str(path)],
                            capture_output=True, check=False)
    if result.returncode != 0:
        raise ValueError(f"{path} is not a provisioning profile")
    return plistlib.loads(result.stdout)


def team(profile: dict) -> str | None:
    teams = profile.get("TeamIdentifier") or []
    return teams[0] if teams else None


def problems(
    profile: dict,
    *,
    bundle_id: str,
    certificate: str,
    now: datetime.datetime,
    device: str | None = None,
    distribution: bool = False,
    min_days: int = 0,
) -> list[str]:
    """Why `profile` can't sign `bundle_id` with `certificate` for iCloud sync; empty when it can."""
    entitlements = profile.get("Entitlements") or {}
    found: list[str] = []
    if "OSX" not in (profile.get("Platform") or []):
        found.append("it isn't a macOS profile")
    expected_id = f"{team(profile)}.{bundle_id}"
    if entitlements.get(APPLICATION_IDENTIFIER) != expected_id:
        found.append(f"it's for {entitlements.get(APPLICATION_IDENTIFIER)}, not {expected_id}")
    certificates = {hashlib.sha1(der).hexdigest().upper() for der in profile.get("DeveloperCertificates") or []}
    if certificate.upper() not in certificates:
        found.append("it doesn't include the signing certificate; regenerate it with that certificate")
    expiry = profile.get("ExpirationDate")
    if expiry is None or expiry <= now:
        found.append(f"it expired {expiry}")
    elif expiry <= now + datetime.timedelta(days=min_days):
        found.append(f"it expires {expiry}, within {min_days} days")
    if distribution:
        if profile.get("ProvisionedDevices") or not profile.get("ProvisionsAllDevices"):
            found.append("it's a development profile; releases need a Developer ID one")
    elif device is not None and device not in (profile.get("ProvisionedDevices") or []):
        found.append(f"it doesn't list this Mac ({device}); add it in Devices, then regenerate the profile")
    if CONTAINER not in (entitlements.get(CONTAINERS) or []):
        found.append(f"its App ID has no {CONTAINER}: assign it under iCloud, save the App ID, then regenerate the profile")
    services = entitlements.get(SERVICES)
    if services != "*" and "CloudKit" not in (services or []):
        found.append("its App ID doesn't include CloudKit")
    push = "production" if distribution else "development"
    if entitlements.get(PUSH) != push:
        found.append(f"its push environment is {entitlements.get(PUSH)}, expected {push}; enable Push Notifications on the App ID")
    environments = entitlements.get("com.apple.developer.icloud-container-environment")
    environments = [environments] if isinstance(environments, str) else (environments or [])
    if distribution and "Production" not in environments:
        found.append("it doesn't allow CloudKit's Production environment")
    return found


def signed_entitlements(profile: dict, template: dict) -> dict:
    """`template` with the application and team identifiers the profile grants."""
    entitlements = dict(template)
    entitlements[APPLICATION_IDENTIFIER] = (profile.get("Entitlements") or {}).get(APPLICATION_IDENTIFIER)
    entitlements[TEAM_IDENTIFIER] = team(profile)
    return entitlements


def utc_now() -> datetime.datetime:
    # `plistlib` reads profile dates as naive UTC.
    return datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)


def main(arguments: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    check = commands.add_parser("check")
    check.add_argument("profile", type=Path)
    find = commands.add_parser("find")
    find.add_argument("directory", type=Path)
    for command in (check, find):
        command.add_argument("--bundle-id", required=True)
        command.add_argument("--certificate", required=True)
        command.add_argument("--device")
    check.add_argument("--distribution", action="store_true")
    check.add_argument("--min-days", type=int, default=0)
    entitlements = commands.add_parser("entitlements")
    entitlements.add_argument("profile", type=Path)
    entitlements.add_argument("template", type=Path)
    entitlements.add_argument("output", type=Path)
    options = parser.parse_args(arguments)

    try:
        if options.command == "check":
            found = problems(
                decode(options.profile),
                bundle_id=options.bundle_id,
                certificate=options.certificate,
                now=utc_now(),
                device=options.device,
                distribution=options.distribution,
                min_days=options.min_days,
            )
            for problem in found:
                print(f"error: {options.profile.name}: {problem}", file=sys.stderr)
            return 1 if found else 0
        if options.command == "find":
            # The usable profile that lasts longest, among those Xcode and the portal leave in the folder.
            candidates = sorted(options.directory.glob("*.mobileprovision")) + sorted(options.directory.glob("*.provisionprofile"))
            usable = []
            # Why each profile made for this app can't be used, said only when none can: the folder holds every app's.
            unusable: list[tuple[Path, list[str]]] = []
            for path in candidates:
                try:
                    profile = decode(path)
                except ValueError:
                    continue
                found = problems(profile, bundle_id=options.bundle_id, certificate=options.certificate, now=utc_now(), device=options.device)
                if not found:
                    usable.append((profile["ExpirationDate"], path))
                elif str((profile.get("Entitlements") or {}).get(APPLICATION_IDENTIFIER, "")).endswith("." + options.bundle_id):
                    unusable.append((path, found))
            if not usable:
                for path, found in unusable:
                    for problem in found:
                        print(f"note: {path.name}: {problem}", file=sys.stderr)
                return 1
            print(max(usable)[1])
            return 0
        template = plistlib.loads(options.template.read_bytes())
        options.output.write_bytes(plistlib.dumps(signed_entitlements(decode(options.profile), template)))
        return 0
    except (ValueError, subprocess.CalledProcessError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
