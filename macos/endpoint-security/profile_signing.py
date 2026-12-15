"""Derive narrowly scoped signing settings from an Apple development profile."""
import datetime
import hashlib
import json
import plistlib
import subprocess
import sys
from pathlib import Path


def command(*args):
    return subprocess.check_output(args)


def prepare(profile_path, bundle_id, capability, out):
    profile = plistlib.loads(command(
        "/usr/bin/openssl", "cms", "-verify", "-inform", "DER", "-noverify",
        "-in", profile_path,
    ))
    hardware = json.loads(command("/usr/sbin/system_profiler", "SPHardwareDataType", "-json"))["SPHardwareDataType"][0]
    udid = hardware.get("provisioning_UDID") or hardware.get("platform_UUID")
    if not udid:
        raise ValueError("Cannot identify the development Mac.")
    if profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        raise ValueError("Development profile has expired.")
    if udid.lower() not in {device.lower() for device in profile.get("ProvisionedDevices", [])}:
        raise ValueError("Development profile does not include this Mac.")

    allowed = profile["Entitlements"]
    app_id_key = "com.apple.application-identifier"
    team_key = "com.apple.developer.team-identifier"
    if allowed.get(app_id_key) != allowed.get(team_key, "") + "." + bundle_id:
        raise ValueError(f"Expected a development profile for {bundle_id}.")
    if allowed.get(capability) is not True:
        raise ValueError(f"The profile must authorize {capability}.")

    identities = command("/usr/bin/security", "find-identity", "-v", "-p", "codesigning").decode()
    for cert in profile["DeveloperCertificates"]:
        fingerprint = hashlib.sha1(cert).hexdigest().upper()
        if fingerprint in identities:
            break
    else:
        raise ValueError("No valid local code-signing key matches the profile.")

    with Path(out).open("wb") as handle:
        plistlib.dump({key: allowed[key] for key in (app_id_key, team_key, capability)}, handle)
    print(fingerprint)


if __name__ == "__main__":
    try:
        prepare(*sys.argv[1:])
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
