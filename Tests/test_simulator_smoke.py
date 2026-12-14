"""Release-gate regressions: infrastructure recovery must not hide real failures."""
import importlib.util
import json
import re
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "simulator_smoke", Path(__file__).resolve().parents[1] / "scripts/simulator-smoke.py")
smoke = importlib.util.module_from_spec(spec)
spec.loader.exec_module(smoke)

BOOTSTRAP = (
    "Early unexpected exit, operation never finished bootstrapping - no restart will be attempted. "
    "(Underlying Error: The test runner crashed while preparing to run tests: "
    "CarPlayVideoUITests-Runner at -[XCTWaiter(StallHandling) handleStalledWait:])"
)


def case(suite, method, state):
    target = "CarPlayVideoUITests" if suite in {"CarWindowBrowserUITests", "PhoneNavigationTests"} else "CarPlayVideoCarPlayTests"
    return f"Test Case '-[{target}.{suite} {method}]' {state} (0.1 seconds).\n"


class WindowReleaseGateTests(unittest.TestCase):
    def test_window_manifest_matches_all_swift_methods_in_selected_classes(self):
        root = Path(__file__).resolve().parents[1]
        self.assertTrue({"IPTVImportTests", "BrowserAudioHandoffTests"} <= smoke.WINDOW_TESTS.keys())
        for suite, expected in smoke.WINDOW_TESTS.items():
            with self.subTest(suite=suite):
                folder = "UITests" if suite in {"CarWindowBrowserUITests", "PhoneNavigationTests"} else "CarPlayTests"
                source = (root / folder / f"{suite}.swift").read_text(encoding="utf-8")
                # The UI file also contains an optional live suite with its own gate.
                body = source.split(f"final class {suite}:", 1)[1].split("\n}", 1)[0]
                methods = set(re.findall(r"^    func (test\w+)\(\)", body, re.MULTILINE))
                self.assertEqual(methods, expected)

    def test_pinned_runtime_does_not_silently_select_a_newer_or_tablet_simulator(self):
        catalog = {"devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
                {"name": "iPhone Newer", "isAvailable": True, "state": "Booted", "udid": "newer"}],
            "com.apple.CoreSimulator.SimRuntime.iOS-27-1": [
                {"name": "iPad", "isAvailable": True, "state": "Booted", "udid": "tablet"},
                {"name": "iPhone Duo", "isAvailable": True, "state": "Shutdown", "udid": "pinned"}],
        }}
        with patch.object(smoke, "run", return_value=SimpleNamespace(stdout=json.dumps(catalog))):
            self.assertEqual(smoke.available_iphone(27, "27.1"), ((27, 1), False, "pinned"))
            self.assertIsNone(smoke.available_iphone(27, "27.0"))
            self.assertEqual(smoke.available_iphone(27), ((27, 2), True, "newer"))

    def test_observed_bootstrap_failure_can_retry_even_when_xcresult_counts_it(self):
        summary = {"passedTests": 13, "failedTests": 1, "skippedTests": 0,
                   "testFailures": [{"failureText": BOOTSTRAP}]}
        self.assertTrue(smoke.window_bootstrap_failure(BOOTSTRAP, summary))

    def test_timeout_alone_and_other_runner_crashes_are_not_retried(self):
        for log in ("Window command exceeded 1320s", "CarPlayVideoUITests-Runner crashed", ""):
            with self.subTest(log=log):
                self.assertFalse(smoke.window_bootstrap_failure(log, None))

    def test_assertions_failed_cases_and_started_ui_tests_are_never_retried(self):
        failures = (
            case("BrowserSessionTests", "testInput", "failed"),
            case("CarWindowBrowserUITests", "testPage", "started"),
            case("PhoneNavigationTests", "testCast", "started"),
            "Test Suite 'CarWindowBrowserUITests' started at 2026-12-09",
            "BrowserTests.swift:50: error: -[CarPlayVideoUITests.BrowserTests testPage] : XCTAssertTrue failed",
            "Test Case 'SomeSuite.testInput()' failed (0.1 seconds).",
        )
        for failure in failures:
            with self.subTest(failure=failure):
                self.assertFalse(smoke.window_bootstrap_failure(BOOTSTRAP + failure, None))
        self.assertFalse(smoke.window_bootstrap_failure(BOOTSTRAP, {
            "passedTests": 12, "failedTests": 2, "skippedTests": 0}))
        self.assertFalse(smoke.window_bootstrap_failure(BOOTSTRAP, {
            "testFailures": [{"failureText": "The actual video did not advance"}]}))

    def test_all_mandatory_cases_and_clean_summary_are_required(self):
        log = "".join(case(suite, method, "passed")
                      for suite, methods in smoke.WINDOW_TESTS.items() for method in methods)
        count = sum(map(len, smoke.WINDOW_TESTS.values()))
        summary = {"passedTests": count, "failedTests": 0, "skippedTests": 0}
        self.assertTrue(smoke.window_tests_passed(log, summary))
        self.assertFalse(smoke.window_tests_passed(log, None))
        self.assertFalse(smoke.window_tests_passed(log, {**summary, "skippedTests": 1}))
        self.assertFalse(smoke.window_tests_passed(log, {**summary, "failedTests": 1}))
        missing_ui = "".join(line + "\n" for line in log.splitlines() if "CarPlayVideoUITests." not in line)
        self.assertFalse(smoke.window_tests_passed(missing_ui, {**summary, "passedTests": 13}))
        self.assertFalse(smoke.window_tests_passed(missing_ui, summary))
        self.assertFalse(smoke.window_tests_passed(log + case("BrowserSessionTests", "testInput", "failed"), summary))


if __name__ == "__main__":
    unittest.main()
