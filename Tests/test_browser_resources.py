import json
import re
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Resources"


def read_strings(file):
    pairs = {}
    for line in file.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        key, value = line.removesuffix(";").split(" = ", 1)
        key, value = json.loads(key), json.loads(value)
        if key in pairs or not value.strip() or not line.endswith(";"):
            raise ValueError(f"Invalid or duplicate entry in {file}: {key}")
        pairs[key] = value
    return pairs


class BrowserResources(unittest.TestCase):
    def test_language_keys_and_screen_sharing_usage(self):
        base = read_strings(RESOURCES / "tr.lproj/Localizable.strings")
        for language in ("tr", "en", "de", "es", "fr", "it", "pt-BR"):
            folder = RESOURCES / f"{language}.lproj"
            strings = read_strings(folder / "Localizable.strings")
            self.assertEqual(set(base), set(strings), language)
            self.assertIn("NSScreenCaptureUsageDescription", read_strings(folder / "InfoPlist.strings"))
            if language != "tr":
                for key in ["Ana Sayfa", "Favoriler", "Yayınla", "Tarayıcı", "Git", "Ara", "Son izlenenler"]:
                    self.assertNotEqual(strings[key], key, language)

    def test_screen_sharing_tips_are_localizable_in_all_seven_languages(self):
        view = (ROOT / "App/ScreenCast/ScreenCastPhoneView.swift").read_text(encoding="utf-8")
        self.assertIn("tip(_ symbol: String, _ message: LocalizedStringKey)", view)
        keys = re.findall(r'tip\("[^"]+", "([^"]+)"\)', view)
        self.assertGreaterEqual(len(keys), 6)
        for language in ("tr", "en", "de", "es", "fr", "it", "pt-BR"):
            strings = read_strings(RESOURCES / f"{language}.lproj/Localizable.strings")
            for key in keys:
                self.assertIn(key, strings, language)
                if language != "tr":
                    self.assertNotEqual(strings[key], key, language)

    def test_uikit_strings_have_source_entries(self):
        keys = read_strings(RESOURCES / "tr.lproj/Localizable.strings")
        pattern = re.compile(r'String\(localized:\s*("(?:\\.|[^"\\])*")\)')
        for file in (ROOT / "App").rglob("*.swift"):
            for literal in pattern.findall(file.read_text(encoding="utf-8")):
                self.assertIn(json.loads(literal), keys, str(file))

    def test_filter_only_matches_third_party_ad_subresources(self):
        rules = json.loads((RESOURCES / "BrowserAds.json").read_text(encoding="utf-8"))
        regexes = []
        for rule in rules:
            trigger = rule["trigger"]
            self.assertEqual(trigger["load-type"], ["third-party"])
            self.assertEqual(rule["action"], {"type": "block"})
            self.assertTrue(set(trigger["resource-type"]).isdisjoint({"media", "document"}))
            regexes.append(re.compile(trigger["url-filter"]))

        def matched(url):
            return any(regex.search(url) for regex in regexes)

        self.assertTrue(matched("https://ads.example.doubleclick.net/a.js"))
        self.assertTrue(matched("https://googlesyndication.com/image"))
        for url in ("https://www.youtube.com/watch?v=1", "https://i.ytimg.com/vi/123/a.jpg",
                    "https://example.org/?x=doubleclick.net/", "https://notdoubleclick.net/v",
                    "https://doubleclick.net.example.org/", "https://r1.googlevideo.com/sample"):
            self.assertFalse(matched(url), url)

    def test_localized_arguments_match(self):
        base = read_strings(RESOURCES / "tr.lproj/Localizable.strings")
        for path in RESOURCES.glob("*.lproj/Localizable.strings"):
            translations = read_strings(path)
            for key, value in base.items():
                self.assertEqual(re.findall(r"%[d@]", value), re.findall(r"%[d@]", translations[key]), key)

    def test_home_catalog_and_mark(self):
        for relative in ["Application/PhoneHomeView.swift", "Browser/BrowserShortcuts.swift",
                         "Browser/CarShortcutArtwork.swift"]:
            self.assertNotIn("tabii", (ROOT / "App" / relative).read_text(encoding="utf-8"))
        catalog = RESOURCES / "Assets.xcassets"
        self.assertEqual((catalog / "CarPlayVideoMark.imageset/CarPlayVideoMark.png").read_bytes(),
                         (catalog / "AppIcon.appiconset/CarPlayVideoIcon.png").read_bytes())
