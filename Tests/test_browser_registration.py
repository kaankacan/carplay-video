"""Keep the shipped car window distinct from a template-only audio build."""
from pathlib import Path
import runpy
import unittest


verify = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/verify-ipa.py"))


class BrowserRegistrationTests(unittest.TestCase):
    def setUp(self):
        self.permissions = {key: True for key in verify["required_carplay_entitlements"]("browser")}
        self.window = {"UISceneConfigurationName": "CarPlay Browser",
                       "UISceneClassName": "UIWindowScene",
                       "UISceneDelegateClassName": "CarPlayVideo.CarWindowSceneDelegate"}
        self.scenes = {"UIWindowSceneSessionRoleCarPlay": [self.window]}
        self.info = {"AVInitialRouteSharingPolicy": "LongFormVideo",
                     "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": True,
                                                    "UISceneConfigurations": self.scenes}}

    def check_window(self):
        verify["verify_carplay"](self.info, self.permissions, "browser")

    def test_browser_is_valid_with_both_permissions(self):
        self.check_window()

    def test_audio_template_is_rejected_even_with_both_permissions(self):
        self.scenes["CPTemplateApplicationSceneSessionRoleApplication"] = [
            {"UISceneClassName": "CPTemplateApplicationScene",
             "UISceneDelegateClassName": "CarPlayVideo.CarAudioSceneDelegate"}]
        with self.assertRaises(SystemExit):
            self.check_window()
        del self.scenes["UIWindowSceneSessionRoleCarPlay"]
        with self.assertRaises(SystemExit):
            self.check_window()

    def test_wrong_delegate_or_missing_window_is_rejected(self):
        self.window["UISceneDelegateClassName"] = "CarPlayVideo.CarAudioSceneDelegate"
        with self.assertRaises(SystemExit):
            self.check_window()
        self.scenes.clear()
        with self.assertRaises(SystemExit):
            self.check_window()
