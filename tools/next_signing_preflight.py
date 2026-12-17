#!/usr/bin/env python3
"""Inspect Next development and App Store signing prerequisites without changing signing assets."""
import argparse
from datetime import datetime, timezone
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

if __package__:
    from .verify_next_release_account import public_key, valid_origin
else:
    from verify_next_release_account import public_key, valid_origin

ROOT = Path(__file__).resolve().parents[1] / "Next"
APP = "com.matta.Next"
WIDGET = APP + ".nextWidget"
TARGETS = {"Next": APP, "nextWidgetExtension": WIDGET}
GROUP = "group.com.matta.Next"
GROUP_KEY = "com.apple.security.application-groups"
APPLE_KEY = "com.apple.developer.applesignin"
PLATFORMS = {"iphoneos", "iphonesimulator", "macosx"}


def run(*args):
    try:
        result = subprocess.run(args, capture_output=True, timeout=30, check=False)
        return result.stdout if result.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def decode(data, decoder):
    try:
        result = decoder(data) if data else None
    except (ValueError, TypeError, OSError):
        return {}
    return result if isinstance(result, dict) else {}


def read(path, decoder=plistlib.loads):
    try:
        return decode(path.read_bytes(), decoder)
    except OSError:
        return {}


def identities(data):
    roles = {"development": set(), "distribution": set()}
    for line in (data or b"").decode(errors="replace").splitlines():
        match = re.match(r'\s*\d+\)\s+([A-Fa-f0-9]{40})\s+"([^"]+)"', line)
        if match:
            digest, common_name = match.groups()
            if common_name.startswith(("Apple Development:", "iPhone Developer:", "Mac Developer:")):
                roles["development"].add(digest.upper())
            if common_name.startswith(("Apple Distribution:", "iPhone Distribution:", "3rd Party Mac Developer Application:")):
                roles["distribution"].add(digest.upper())
    return roles


def load_profiles():
    library = Path.home() / "Library"
    locations = [library / "MobileDevice/Provisioning Profiles",
                 library / "Developer/Xcode/UserData/Provisioning Profiles"]
    paths = {path for location in locations for path in location.glob("*")
             if path.suffix in {".mobileprovision", ".provisionprofile"}}
    return [profile for path in sorted(paths) if
            (profile := decode(run("security", "cms", "-D", "-i", str(path)), plistlib.loads))]


def can_sign(profile, bundle_id, platform, team, mode, device, local_identities, now):
    ent = profile.get("Entitlements", {})
    identifier = ent.get("application-identifier", ent.get("com.apple.application-identifier", ""))
    prefixes = profile.get("ApplicationIdentifierPrefix", [team])
    if (platform not in profile.get("Platform", []) or team not in profile.get("TeamIdentifier", [])
            or not any(fnmatch.fnmatchcase(prefix + "." + bundle_id, identifier) for prefix in prefixes)):
        return None
    devices = profile.get("ProvisionedDevices", [])
    debug_enabled = ent.get("get-task-allow", ent.get("com.apple.security.get-task-allow"))
    if mode == "development":
        if not devices or debug_enabled is False:
            return None
    elif devices or debug_enabled is True or profile.get("ProvisionsAllDevices"):
        return None
    problems = []
    expiry = profile.get("ExpirationDate")
    if not isinstance(expiry, datetime) or expiry.replace(tzinfo=timezone.utc) <= now:
        problems.append("expired")
    if mode == "development" and (not device or device.upper() not in {d.upper() for d in devices}):
        problems.append("device absent from profile")
    if GROUP not in ent.get(GROUP_KEY, []):
        problems.append("App Group missing")
    if bundle_id == APP and "Default" not in ent.get(APPLE_KEY, []):
        problems.append("Sign in with Apple missing")
    fingerprints = {hashlib.sha1(cert).hexdigest().upper() for cert in profile.get("DeveloperCertificates", [])
                    if isinstance(cert, bytes)}
    if not fingerprints.intersection(local_identities):
        problems.append("no matching local signing identity")
    return problems


def device_list():
    with tempfile.TemporaryDirectory(prefix="next-preflight-") as directory:
        output = Path(directory) / "devices.json"
        listing = run("xcrun", "devicectl", "list", "devices", "--timeout", "8", "--json-output", str(output))
        data = read(output, json.loads)
    physical = [d for d in data.get("result", {}).get("devices", [])
                if d.get("hardwareProperties", {}).get("reality") == "physical"]
    available = set()
    for line in (listing or b"").decode(errors="replace").splitlines():
        match = re.search(r"([A-Fa-f0-9-]+) \(UDID\)\s+(?:available|connected)\b", line)
        if match:
            available.add(match.group(1).upper())
    return physical, available, listing is not None and bool(data)


class Report:
    def __init__(self):
        self.failures = 0

    def check(self, passed, label, repair):
        self.failures += not passed
        print(f"{'PASS' if passed else 'FAIL'}  {label}")
        if not passed:
            print(f"      {repair}")

    def note(self, label, detail):
        print(f"INFO  {label}")
        print(f"      {detail}")


def manifest(path):
    privacy = read(path)
    return type(privacy.get("NSPrivacyTracking")) is bool and all(
        isinstance(privacy.get(key), list) for key in (
            "NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes", "NSPrivacyAccessedAPITypes")) and all(
        isinstance(entry, dict) and entry.get("NSPrivacyAccessedAPIType") and entry.get("NSPrivacyAccessedAPITypeReasons")
        for entry in privacy.get("NSPrivacyAccessedAPITypes", []))


def project_checks(report):
    data = decode(run("plutil", "-convert", "json", "-o", "-", str(ROOT / "Next.xcodeproj/project.pbxproj")), json.loads)
    objects = data.get("objects", {})
    teams = {}
    for name, bundle in TARGETS.items():
        target = next((obj for obj in objects.values() if obj.get("isa") == "PBXNativeTarget"
                       and obj.get("name") == name), {})
        cfg_ids = objects.get(target.get("buildConfigurationList"), {}).get("buildConfigurations", [])
        configs = {objects[k]["name"]: objects[k].get("buildSettings", {}) for k in cfg_ids}
        for mode in ("Debug", "Release"):
            settings = configs.get(mode, {})
            report.check(settings.get("PRODUCT_BUNDLE_IDENTIFIER") == bundle
                         and set(settings.get("SUPPORTED_PLATFORMS", "").split()) == PLATFORMS
                         and set(settings.get("TARGETED_DEVICE_FAMILY", "").split(",")) == {"1", "2"}
                         and settings.get("IPHONEOS_DEPLOYMENT_TARGET") == "18.0"
                         and settings.get("MACOSX_DEPLOYMENT_TARGET") == "15.0"
                         and settings.get("SUPPORTS_MACCATALYST", "NO") == "NO"
                         and settings.get("SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD", "NO") == "NO",
                         f"{name} {mode} bundle ID and Apple platform settings",
                         "Set supported platforms to iphoneos iphonesimulator macosx and device families to iPhone and iPad in both targets.")
            for sdk in ("iOS", "macOS"):
                path = settings.get("CODE_SIGN_ENTITLEMENTS", "")
                if sdk == "macOS":
                    path = settings.get("CODE_SIGN_ENTITLEMENTS[sdk=macosx*]", path)
                ent = read(ROOT / path)
                report.check(GROUP in ent.get(GROUP_KEY, [])
                             and (bundle != APP or "Default" in ent.get(APPLE_KEY, []))
                             and (bundle != APP or sdk != "macOS" or
                                  (ent.get("com.apple.security.app-sandbox") is True and
                                   ent.get("com.apple.security.personal-information.calendars") is True)),
                             f"{name} {mode} {sdk} source entitlements",
                             "Keep the same App Group in the app, widget and container code. Enable Apple login on the app and App Sandbox with Calendar access on macOS.")
            if mode == "Release":
                teams[bundle] = settings.get("DEVELOPMENT_TEAM")
                report.check(bool(teams[bundle]), f"{name} Release signing team",
                             "Select the Next team under Signing & Capabilities for the Release configuration.")
    for path in ("Next/PrivacyInfo.xcprivacy", "nextWidget/PrivacyInfo.xcprivacy",
                 "NextStorage/Sources/NextDomain/Resources/PrivacyInfo.xcprivacy"):
        report.check(manifest(ROOT / path), f"Privacy manifest {path}",
                     "Restore the manifest with valid tracking, collected data and required reason declarations.")
    report.check(read(ROOT / "nextWidget/Info.plist").get("NSExtension", {}).get("NSExtensionPointIdentifier")
                 == "com.apple.widgetkit-extension", "Widget extension point",
                 "Set NSExtensionPointIdentifier to com.apple.widgetkit-extension in the widget Info.plist.")
    icon = read(ROOT / "nextWidget/Assets.xcassets/AppIcon.appiconset/Contents.json", json.loads)
    filenames = [entry["filename"] for entry in icon.get("images", []) if entry.get("filename")]
    report.note("Widget AppIcon source assets", f"{len(filenames)} dedicated images declared. Confirm host icon and gallery rendering on the signed candidate.")
    report.check(all((ROOT / "nextWidget/Assets.xcassets/AppIcon.appiconset" / name).is_file() for name in filenames),
                 "Referenced widget icon files", "Restore every referenced image or remove stale asset catalog references.")
    return teams


def profile_check(report, profiles, bundle, platform, team, mode, device, local_ids, label):
    candidates = [issues for p in profiles if (issues := can_sign(
        p, bundle, platform, team, mode, device, local_ids, datetime.now(timezone.utc))) is not None]
    best = min(candidates, key=len) if candidates else ["no matching profile"]
    if mode == "development":
        repair = "Refresh the development profile for this target and platform with the device registered, App Group and a matching Apple Development certificate."
    else:
        repair = "Generate and install an App Store profile for this target and platform with App Group and the matching Apple Distribution certificate."
    if bundle == APP:
        repair += " Include Sign in with Apple on the app identifier."
    report.check(not best, label + (": " + ", ".join(best) if best else ""), repair)


def check_archive(report, archive):
    app = archive / "Products/Applications/Next.app"
    widget = app / "PlugIns/nextWidgetExtension.appex"
    for bundle, expected in ((app, APP), (widget, WIDGET)):
        info = read(bundle / "Info.plist")
        actual = decode(run("codesign", "-d", "--entitlements", ":-", str(bundle)), plistlib.loads)
        report.check(info.get("CFBundleIdentifier") == expected and
                     set(info.get("CFBundleSupportedPlatforms", [])) == {"iPhoneOS"},
                     f"{bundle.name} archive platform and bundle ID",
                     "Build and archive the Next iOS Release scheme and inspect the app and widget products.")
        report.check(run("codesign", "--verify", "--strict", str(bundle)) is not None,
                     f"{bundle.name} archive signature", "Rebuild the Release archive with eligible signing assets.")
        report.check(GROUP in actual.get(GROUP_KEY, []) and
                     (expected != APP or "Default" in actual.get(APPLE_KEY, [])),
                     f"{bundle.name} signed App Group and login entitlements",
                     "Rearchive with profiles carrying the App Group on both targets and Sign in with Apple on the app.")
        report.check(manifest(bundle / "PrivacyInfo.xcprivacy"), f"{bundle.name} packaged privacy manifest",
                     "Ensure PrivacyInfo.xcprivacy belongs to the target resources and rearchive.")
        entitlement = actual.get("get-task-allow")
        report.note(f"{bundle.name} signing mode",
                    "Development signature. App Store export needs distribution signing." if entitlement is True
                    else "get-task-allow is disabled." if entitlement is False else "get-task-allow is absent.")
        if expected == APP:
            report.note("Archive encryption declaration",
                        "Boolean ITSAppUsesNonExemptEncryption is present." if type(info.get("ITSAppUsesNonExemptEncryption")) is bool
                        else "Confirm export compliance with the release owner. Answer the App Store Connect questionnaire or set an approved Boolean in AppInfo.plist.")
            report.check(bool(info.get("CFBundleIcons")), "Application icon metadata",
                         "Set the app icon asset to NextIcon and verify CFBundleIcons in a new iOS archive.")
            public_settings(report, info.get("NextSupabaseURL", ""), info.get("NextSupabasePublishableKey", ""), "Archive")
        else:
            report.check(info.get("NSExtension", {}).get("NSExtensionPointIdentifier") == "com.apple.widgetkit-extension"
                         and (bundle / info.get("CFBundleExecutable", "missing")).is_file(), "Archive WidgetKit configuration and executable",
                         "Rearchive with WidgetKit configuration and the extension executable included.")
            report.note("Archive widget asset catalog",
                        "Compiled catalog present." if (bundle / "Assets.car").is_file() else
                        "No compiled catalog. This target has no populated image or color sets and draws its artwork in SwiftUI. Confirm gallery rendering on a device.")
    report.check(manifest(app / "GRDB_GRDB.bundle/PrivacyInfo.xcprivacy"), "Packaged GRDB privacy manifest",
                 "Confirm the GRDB package includes its privacy resource and rearchive.")
    report.check(manifest(app / "NextStorage_NextDomain.bundle/PrivacyInfo.xcprivacy"), "Packaged NextDomain privacy manifest",
                 "Include the NextDomain package resource bundle in the app and rearchive.")


def public_settings(report, url, key, label):
    for valid, name in ((isinstance(url, str) and valid_origin(url), "URL"),
                        (isinstance(key, str) and public_key(key), "PUBLISHABLE_KEY")):
        report.check(valid, f"{label} public NEXT_SUPABASE_{name}",
                     f"Set NEXT_PUBLIC_SUPABASE_{name} to the authorized public value in Next/Account.local.xcconfig or the archive build settings.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Existing iOS .xcarchive to inspect")
    args = parser.parse_args()
    report = Report()
    teams = project_checks(report)
    cert_data = run("security", "find-identity", "-v", "-p", "codesigning")
    local = identities(cert_data)
    for role in ("development", "distribution"):
        report.check(bool(local[role]), f"Local valid {role} signing identities ({len(local[role])})",
                     f"Install an Apple {role.title()} certificate with its corresponding private key in Keychain.")
    phones, available, scanned = device_list()
    report.check(scanned, "Physical device inventory", "Install or select a full Xcode and rerun with CoreDevice access.")
    candidates = []
    for number, phone in enumerate(phones, 1):
        hw = phone.get("hardwareProperties", {})
        udid = hw.get("udid", "")
        paired = phone.get("connectionProperties", {}).get("pairingState") == "paired"
        developer = phone.get("deviceProperties", {}).get("developerModeStatus") == "enabled"
        ready = udid.upper() in available and paired and developer
        label = f"Physical iOS device {number}"
        report.check(ready, label + f" ({hw.get('marketingName', 'model unavailable')})", "Connect and trust the device, unlock it and enable Developer Mode.")
        if ready:
            candidates.append((udid, label))
    report.check(bool(candidates), "Available iPhone or iPad", "Connect and unlock a registered device in Xcode Devices and Simulators.")
    mac_data = decode(run("system_profiler", "SPHardwareDataType", "-json"), json.loads)
    mac_id = next(iter(mac_data.get("SPHardwareDataType", [])), {}).get("provisioning_UDID")
    report.check(bool(mac_id), "Current physical Mac provisioning inventory", "Run preflight on the Mac used for acceptance.")
    profiles = load_profiles()
    for bundle, team in teams.items():
        for device, label in candidates:
            profile_check(report, profiles, bundle, "iOS", team, "development", device, local["development"],
                          f"{bundle} {label} development profile")
        profile_check(report, profiles, bundle, "OSX", team, "development", mac_id, local["development"],
                      f"{bundle} current Mac development profile")
        profile_check(report, profiles, bundle, "iOS", team, "distribution", None, local["distribution"],
                      f"{bundle} iOS distribution profile")
        profile_check(report, profiles, bundle, "OSX", team, "distribution", None, local["distribution"],
                      f"{bundle} macOS App Store distribution profile")
    url = os.environ.get("NEXT_PUBLIC_SUPABASE_URL", "")
    key = os.environ.get("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "")
    if args.archive:
        check_archive(report, args.archive)
        if not (valid_origin(url) and public_key(key)):
            if (ROOT / "Account.local.xcconfig").is_file():
                report.note("Current build account inputs",
                            "Account.local.xcconfig exists. Check effective inputs by archiving and inspecting the result.")
            else:
                report.note("Current build account inputs",
                            "Public values are missing from the environment and Account.local.xcconfig. Supply the authorized public inputs when creating the next archive.")
    else:
        report.note("Archive unavailable", "Pass --archive PATH to verify the packaged settings, entitlements, assets and privacy manifests.")
        public_settings(report, url, key, "Environment")
    return int(report.failures != 0)


if __name__ == "__main__":
    raise SystemExit(main())
