"""Verify a signed CarPlayVideo IPA or its simulator build products."""

import argparse
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def profile_allows(value, rules):
    return any(value == rule or (rule.endswith("*") and value.startswith(rule[:-1])) for rule in rules)


def required_carplay_entitlements(category):
    if category in {"audio-video", "browser"}:
        return {"com.apple.developer.carplay-audio", "com.apple.developer.carplay-video"}
    return {f"com.apple.developer.carplay-{category}"} if category else set()


def verify_carplay(info, entitlements, category):
    claimed = {key for key in entitlements if key.startswith("com.apple.developer.carplay-")
               or key == "com.apple.developer.playable-content"}
    expected = required_carplay_entitlements(category)
    require(claimed == expected, f"Unexpected CarPlay capabilities: {claimed}; expected {expected}")
    if not category:
        return
    require(all(entitlements[key] is True for key in expected), "All requested CarPlay permissions must be enabled")
    manifest = info.get("UIApplicationSceneManifest", {})
    require(manifest.get("UIApplicationSupportsMultipleScenes") is True, "CarPlay requires scene support")
    configurations = manifest.get("UISceneConfigurations", {})
    scenes = configurations.get("CPTemplateApplicationSceneSessionRoleApplication", [])
    if category != "browser":
        delegate_category = "audio" if category == "audio-video" else category
        expected_delegate = f"CarPlayVideo.Car{delegate_category.title()}SceneDelegate"
        require(len(scenes) == 1 and scenes[0].get("UISceneClassName") == "CPTemplateApplicationScene"
                and scenes[0].get("UISceneDelegateClassName") == expected_delegate,
                f"Expected the CarPlay scene to use {expected_delegate}")
    require(info.get("AVInitialRouteSharingPolicy") == "LongFormVideo",
            "The app must declare the long-form video route for compatible parked vehicles")
    if category == "browser":
        require("CPTemplateApplicationSceneSessionRoleApplication" not in configurations,
                "A template scene would compete with the CarPlay browser window")
        windows = configurations.get("UIWindowSceneSessionRoleCarPlay", [])
        require(len(windows) == 1 and windows[0].get("UISceneConfigurationName") == "CarPlay Browser"
                and windows[0].get("UISceneClassName") == "UIWindowScene"
                and windows[0].get("UISceneDelegateClassName") == "CarPlayVideo.CarWindowSceneDelegate",
                "Expected the CarPlayVideo browser window registration")


def verify_bundle(path, bundle_id, group_suffix, *, category=None):
    info = plistlib.loads((path / "Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == bundle_id, f"Unexpected bundle ID in {path}")
    require(info.get("UIDeviceFamily") == [1], f"Expected an iPhone-only bundle in {path}")
    require(info["CarPlayVideoKeychainSuffix"] == group_suffix, f"Incorrect Keychain suffix in {path}")
    subprocess.run(["codesign", "--verify", "--strict", str(path)], check=True)
    # TN3125: codesign's default DER display is human-readable. Request a property list explicitly.
    signature = subprocess.run(["codesign", "--display", "--entitlements", "-", "--xml", str(path)],
                               capture_output=True, check=True)
    actual = plistlib.loads(signature.stdout)
    profile = subprocess.run(["security", "cms", "-D", "-i", str(path / "embedded.mobileprovision")],
                             capture_output=True, check=True)
    allowed = plistlib.loads(profile.stdout)["Entitlements"]
    verify_carplay(info, actual, category)
    require(all(allowed.get(key) is True for key in required_carplay_entitlements(category)),
            f"Apple profile does not authorize all CarPlay {category} permissions in {path}")
    app_identifier = actual["application-identifier"]
    prefix, separator, signed_id = app_identifier.partition(".")
    require(separator and signed_id == bundle_id, f"Unexpected signed app identifier for {path}")
    require(profile_allows(app_identifier, [allowed["application-identifier"]]), f"Incorrect profile for {path}")
    group = f"{prefix}.{group_suffix}"
    access_groups = actual.get("keychain-access-groups", [])
    require(access_groups and access_groups[0] == group, f"Incorrect default Keychain group in {path}")
    require(profile_allows(group, allowed.get("keychain-access-groups", [])),
            f"Profile does not authorize the shared Keychain group in {path}")
    return info["CFBundleShortVersionString"], info["CFBundleVersion"], group


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--carplay", action="store_const", const="video", dest="category",
                      help="Require Apple's CarPlay video permission for the host")
    mode.add_argument("--category", choices=("video", "audio", "audio-video", "browser"), help="CarPlay entitlement required on the host")
    parser.add_argument("--simulator", action="store_true", help="Inspect simulated entitlements in Xcode DerivedData")
    parser.add_argument("artifact", type=Path, help="Exported IPA or simulator DerivedData directory")
    args = parser.parse_args()
    if args.simulator:
        if not args.category:
            parser.error("--simulator requires a CarPlay category")
        products = args.artifact / "Build/Products/Debug-iphonesimulator"
        xcent_files = list((args.artifact / "Build/Intermediates.noindex").rglob("CarPlayVideo.app-Simulated.xcent"))
        require(len(xcent_files) == 1, "Expected one host simulator entitlements file")
        info = plistlib.loads((products / "CarPlayVideo.app/Info.plist").read_bytes())
        verify_carplay(info, plistlib.loads(xcent_files[0].read_bytes()), args.category)
        print(f"Verified {args.category} simulator entitlements, host scene delegate, and route policy.")
        return
    app_id = os.environ["APP_BUNDLE_ID"]
    suffix = f"{app_id}.inbox"
    with tempfile.TemporaryDirectory(prefix="carplayvideo-ipa-") as directory:
        # ditto preserves the executable modes, bundle resources and symlinks for code signature checks.
        subprocess.run(["ditto", "-x", "-k", str(args.artifact), directory], check=True)
        app_path = Path(directory) / "Payload/CarPlayVideo.app"
        app = verify_bundle(app_path, app_id, suffix, category=args.category)
        extension = verify_bundle(app_path / "PlugIns/CarPlayVideoShare.appex", f"{app_id}.share", suffix)
    require(app == extension, "App and share extension have different versions or default Keychain groups")
    require(app[1] == os.environ["PROJECT_BUILD_NUMBER"], "Unexpected build number")
    print(f"Verified {app_id} {app[0]} ({app[1]}) and its signed share extension.")


if __name__ == "__main__":
    main()
