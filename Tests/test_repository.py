import importlib.util
import json
import plistlib
from pathlib import Path
import re
import unittest
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("tree", ROOT / "scripts/check-tree.py")
tree = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tree)


class RepositoryTests(unittest.TestCase):
    def test_snapshot_guard_rejects_credentials_and_devices(self):
        for name in ("Config/Distribution.p12", ".env.client", "notes.ips",
                     "app.ipa", ".env.local", "Credentials/private.key", "home.m3u8"):
            with self.subTest(name=name):
                self.assertTrue(list(tree.issues(name, b"")))
        for data in (b"ghp_" + b"a" * 36, b"-----BEGIN " + b"PRIVATE KEY-----",
                     b"api_key = '" + b"X" * 30 + b"'", b"eyJ" + b"a" * 24 + b".eyJ" + b"b" * 24 + b"." + b"c" * 20):
            self.assertTrue(list(tree.issues("Example.swift", data)))
        self.assertTrue(list(tree.issues("capture.png", b"\0")))
        self.assertFalse(list(tree.issues("Example.swift", b'let token = "placeholder"')))

    def test_preview_and_share_configuration(self):
        project = (ROOT / "project.yml").read_text(encoding="utf-8")
        self.assertIn("  CarDisplay:", project)
        self.assertIn('"-test-window-browser": true', project)
        app = (ROOT / "App/Application/CarPlayVideoApp.swift").read_text(encoding="utf-8")
        self.assertIn('contains("-test-window-browser")', app)
        for target in ("App", "Share"):
            info = plistlib.loads((ROOT / f"Config/{target}-Info.plist").read_bytes())
            self.assertEqual(info["CarPlayVideoKeychainSuffix"], "$(CARPLAYVIDEO_KEYCHAIN_SUFFIX)")
            ent = plistlib.loads((ROOT / f"Config/{target}.entitlements").read_bytes())
            self.assertEqual(ent["keychain-access-groups"],
                             ["$(AppIdentifierPrefix)$(CARPLAYVIDEO_KEYCHAIN_SUFFIX)"])
        self.assertIn('CARPLAYVIDEO_KEYCHAIN_SUFFIX: "${APP_BUNDLE_ID}.inbox"', project)

    def test_referenced_resources_and_document_links_exist(self):
        for manifest in (ROOT / "Resources/Assets.xcassets").rglob("Contents.json"):
            for item in json.loads(manifest.read_bytes()).get("images", []):
                self.assertTrue((manifest.parent / item["filename"]).is_file())
        for doc in [*ROOT.glob("*.md"), *(ROOT / "docs").rglob("*.md")]:
            for target in re.findall(r"\]\(([^)\s]+)\)", doc.read_text(encoding="utf-8")):
                path = target.split("#")[0]
                if not path or "://" in path:
                    continue
                resource = (doc.parent / unquote(path)).resolve()
                self.assertTrue(resource.is_relative_to(ROOT) and resource.exists(), (doc.name, target))

    def test_reusable_package_stays_independent_of_ui(self):
        for path in (ROOT / "Shared").rglob("*.swift"):
            names = re.findall(r"^import (\w+)", path.read_text(encoding="utf-8"), re.M)
            self.assertLessEqual(set(names), {"Foundation", "CryptoKit", "Security"}, path)
        privacy = plistlib.loads((ROOT / "Resources/PrivacyInfo.xcprivacy").read_bytes())
        self.assertFalse(privacy["NSPrivacyTracking"])
        self.assertEqual(privacy["NSPrivacyCollectedDataTypes"], [])
