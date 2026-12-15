"""Build all test targets, run suites on a supported iPhone runtime, and export the home screenshot."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile
import time


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


WINDOW_TESTS = {
    "BrowserSessionTests": {
        "testAddressesAndSearchesPreserveTheUsersInput",
        "testExternalSchemesAndCredentialBearingAddressesAreRejected",
        "testPhoneTabUsesPersistentDesktopBrowsingAndLocalMediaPlayback",
        "testPhoneAndParkedBrowserSharePersistentCookies",
        "testSwitchingAndClosingTabsAlwaysLeavesAUsableSelection",
        "testBundledFilterCompilesInWebKit",
    },
    "CarWindowBrowserTests": {
        "testFirstFrameAndReactivationShowBothModeChoices",
        "testPhoneHostedControllerRequiresParkAgainAfterInactivity",
        "testElementFullscreenIsEnabledAcrossParkedWindowNavigations",
        "testHomeKeepsSearchVisibleAndShortcutsReachableOnSmallCarDisplays",
        "testCompactToolbarAndPageScalePreserveNavigationControls",
        "testYouTubeSearchKeyboardAndQueryKeepSiteContext",
        "testShellTabsPreserveBrowserAndSavedSiteWhileParkResetClosesEverything",
        "testDirectLinkUsesExistingKeyboardAndAudioModeDoesNotExposeBrowser",
        "testYouTubeHomeReplacesTabAndPreservesSessionAcrossSearch",
        "testOnlyExternalYouTubeMainFrameGetLinksCreateFreshTabs",
        "testStaleSourceFrameCannotReplaceCurrentYouTubeTab",
    },
    "IPTVImportTests": {
        "testLocalFileImportPersistsAndCanBeFilteredByPlaylist",
        "testLargeLocalFileImportsPastSixteenMiBAndSurvivesRelaunch",
        "testLargeDownloadedPlaylistAcceptsContentLengthAndResolvesRedirects",
        "testLargeRefreshThenFailurePreservesSavedChannelsAndSelections",
        "testTruncatedCatalogIsNeverReturnedAsAPartialList",
        "testLegacySnapshotKeepsFavoriteUntilAndAfterFirstSuccessfulWrite",
        "testTwentyFirstPlaylistSurvivesRelaunch",
        "testImportFailuresAreActionableAndRedactProviderSecrets",
        "testRetryRestoresFailedRefreshWithoutDroppingChannels",
        "testSupersedingImportRevokesRetryAndDoesNotPersistFailedLink",
        "testGroupCountsHistoryAndFilters",
        "testChannelGridUsesReusableTilesOnCompactScreen",
    },
    "ScreenCastStateTests": {
        "testStoppedOrReplacedCaptureCannotDeliverOldFrames",
        "testLatestFrameMailboxCoalescesAndClearsWithoutAccumulation",
        "testMailboxCanPublishAndConsumeConcurrently",
        "testTrailingFrameRendersWithoutAnotherSourceFrame",
        "testPendingFramesCoalesceAndPauseReleasesSample",
        "testCaptureMovieBarsRequireTwoMatchingSidesAndStayInsideTheFrame",
        "testCaptureProbeUsesBothAxesAndIgnoresSingleTransitions",
        "testLandscapeMoviesFillTheDisplayAndRetainTheOriginalAspectOption",
        "testManualRotationWorksOnAStaticFrameAndResetRestoresPortrait",
        "testLateCameraSideChangesOnlyAConfirmedSidewaysMovie",
        "testHalfTurnLocksBothLandscapeLayoutsWithoutChangingFill",
        "testOneTapHalfTurnCorrectsAnAlreadyHorizontalFrame",
    },
    "BrowserAudioHandoffTests": {
        "testBrowserRetriesAudioOnlyForCurrentPlayback",
        "testColdYouTubeEntryReusesCleanObserverAndWarmEntriesReplaceIt",
        "testInterruptedRetryDefersToWebKitUntilNextFreshEntry",
        "testStalledVideoOffersRetryDuringFillAndHidesItOnProgress",
        "testLeavingTheBrowserCancelsBusyRouteRetry",
        "testReturningToBrowserWaitsForVLCAndCancelsIfTabChanges",
        "testEmbeddedChannelRestoresPreviousRouteAfterRapidCancellation",
        "testRetiringNativeChannelCannotOverwriteNewOwner",
        "testWebKitHandoffDoesNotFightInterruptionsOrDeactivateAnotherSession",
        "testConsecutiveAudibleWebVideosWithoutChannel",
        "testNativeChannelToFreshAudibleWebVideoAdvances",
        "testNativeFailureToVLCToConsecutiveWebVideos",
        "testNativeChannelToFreshYouTubeSessionAdvances",
        "testVLCChannelToFreshYouTubeSessionAdvances",
        "testInterruptedVLCToWebKitVideoAdvancesWithoutReload",
    },
    "IPTVPhoneCatalogTests": {
        "testLargeCatalogKeepsSearchGlobalAndPlaybackPositionStable",
    },
    "IPTVStressTests": {
        "testSixThousandChannelGridAndFastBrowserHandoffs",
        "testCancelledArtworkDoesNotBlockNextChannel",
    },
    "PhoneNavigationTests": {
        "testPhoneHomeReachesIPTVAndLinkPlayerWithoutOpeningLegacyTools",
        "testCastAndChannelFavoritesAreReachableWithoutStartingScreenCapture",
        "testPrivacyDetailsDescribeLocalStorageAndWebsiteRequests",
        "testLocalizedAppTabs",
        "testBrowserTabAcceptsInputAndRejectsExternalSchemes",
    },
    "StreamPlayerPlaybackTests": {
        "testNativeMP4DisplaysAdvancingFramesAndControlsStopOnChildRemoval",
        "testParkedChannelFillsScreenAcrossVLCFallbackAndResize",
        "testAudioOnlyAndPhoneChannelsKeepOriginalLayout",
        "testVLCAlternateEngineDecodesOwnedMP4AndHonorsControlsAndClose",
        "testRapidChannelChangesOnlyStartTheFinalStream",
        "testAudioReleaseIsCancelledByNewOwner",
        "testVLCStartupRejectsRepeatedPlayAndCancelsOnInterruption",
        "testImmediateVLCToNativeHandoffAndRepeatedClose",
    },
    "CarBrowserKeyboardTests": {
        "testCompactPadLeavesThePageVisibleAndDoesNotSqueezeTheAddress",
        "testCompactRowsKeepURLSymbolsTurkishLettersAndReplacementEditing",
    },
    "SceneRegistrationTests": {
        "testHostRegistersItsCarPlayTemplateDelegate",
        "testBothDelegatesRequireNewModeChoiceEachConnectionAndHideBrowserInAudioMode",
        "testBothDelegatesAcceptParkedConsentWithoutVideoAndStillOfferAudioOnly",
        "testParkedAndAudioLibrariesPreserveSavedMediaAndChangeItsPresentation",
        "testCarBrowserSeparatesSiteLinksFromPlayableVideos",
        "testTypedCarAddressSeparatesWebPagesFromDirectMediaAndRejectsStaleSelections",
        "testYouTubeCatalogUsesOnlyParkedWebPages",
        "testSearchOffersTheTrimmedQueryAndClearsStaleSuggestions",
    },
    "CarWindowBrowserUITests": {
        "testPublicW3CLinkNavigatesToSecondDocumentInPhoneHostedBrowser",
        "testAddressKeysRealPageLinkAndTappedVideoAdvanceInPhoneHostedBrowser",
        "testElementFullscreenPreservesVideoAndReturnsToPage",
        "testNativeVideoFullscreenPreservesPlayback",
        "testStretchButtonFillsVideoAndRestoresPlayback",
        "testStretchButtonFillsIframeVideoAndRestoresPlayback",
        "testParkConfirmationShowsShortcutsAndGoogleSearchUsesCarKeyboard",
        "testYouTubeStyleSearchOpensCarKeyboardAndNavigatesResults",
        "testYouTubeStyleFullscreenFillsVideoWithoutAutomaticOptIn",
        "testYouTubeAutomaticFillSkipsKnownAdUntilFreshPlayGesture",
        "testPhoneLandingKeepsBrowserAndAdvancedToolsReachable",
        "testTappedWebVideoToFreshYouTubeEntryPlaysWithSoundEnabled",
    },
}
CASE_EVENT = re.compile(r"Test Case '-\[(?:\w+\.)?(\w+) (\w+)\]' (started|passed|failed|skipped)")
BOOTSTRAP_ERROR = "Early unexpected exit, operation never finished bootstrapping"


def window_bootstrap_failure(log, summary):
    """Retry only the observed runner startup crash, never an executed UI test."""
    evidence = log + json.dumps(summary or {})
    if not all(message in evidence for message in (
            BOOTSTRAP_ERROR, "CarPlayVideoUITests-Runner", "XCTWaiter(StallHandling)")):
        return False
    events = CASE_EVENT.findall(log)
    if any(state in {"failed", "skipped"} or suite in {"CarWindowBrowserUITests", "PhoneNavigationTests"}
           for suite, _, state in events):
        return False
    if re.search(r"error: -\[|\bXCTAssert\w* failed|\bXCTFail\b|Test Case .+ (?:failed|skipped)\b|"
                 r"Test Suite '(?:CarWindowBrowserUITests|PhoneNavigationTests)' started", log):
        return False
    if summary and (summary.get("failedTests", 0) > 1 or summary.get("skippedTests", 0)):
        return False
    # xcresult counts this runner bootstrap error as one failure, despite no UI case starting.
    failures = (summary or {}).get("testFailures", [])
    return all(BOOTSTRAP_ERROR in json.dumps(failure) for failure in failures)


def window_tests_passed(log, summary):
    required = {(suite, method) for suite, methods in WINDOW_TESTS.items() for method in methods}
    events = CASE_EVENT.findall(log)
    passed = {(suite, method) for suite, method, state in events if state == "passed"}
    return (summary is not None and summary.get("passedTests") == len(required)
            and summary.get("failedTests") == 0 and summary.get("skippedTests") == 0
            and passed == required and not any(state in {"failed", "skipped"} for _, _, state in events))


def bounded_window_run(args, log, seconds, report):
    """Stream the complete command log and stop its process group at a fixed deadline."""
    started = time.monotonic()
    timed_out = False
    with log.open("w", encoding="utf-8") as output, log.open(encoding="utf-8", errors="replace") as reader:
        process = subprocess.Popen(args, stdout=output, stderr=subprocess.STDOUT, start_new_session=True)
        while process.poll() is None:
            chunk = reader.read()
            if chunk:
                print(chunk, end="", flush=True)
            if time.monotonic() - started >= seconds:
                timed_out = True
                report(f"Window command exceeded {seconds}s; stopping it and preserving {log.name}.")
                try:
                    os.killpg(process.pid, signal.SIGINT)
                except ProcessLookupError:
                    pass
                try:
                    process.wait(timeout=30)
                except subprocess.TimeoutExpired:
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    process.wait(timeout=10)
                break
            time.sleep(0.5)
        print(reader.read(), end="", flush=True)
    code = 124 if timed_out else process.returncode
    log.with_suffix(".command.json").write_text(json.dumps({
        "command": args, "returnCode": code, "timedOut": timed_out,
        "elapsedSeconds": round(time.monotonic() - started, 1),
    }, indent=2), encoding="utf-8")
    return code


def window_result(result, report):
    summary = None
    if not result.exists():
        report(f"No result bundle was produced for {result.name}; the command log is retained.")
        return None
    for command in ("summary", "tests"):
        try:
            details = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", command,
                                      "--path", str(result)], capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            report(f"Timed out reading {command} from {result.name}; retaining the original bundle.")
            continue
        result.with_suffix(f".{command}.log").write_text(details.stderr, encoding="utf-8")
        if details.returncode == 0:
            result.with_suffix(f".{command}.json").write_text(details.stdout, encoding="utf-8")
            if command == "summary":
                summary = json.loads(details.stdout)
                report(details.stdout)
    return summary


def run_window_tests(build, test_filter, udid, session, report):
    # A blocked media callback must fail its own case instead of consuming the
    # entire suite deadline. XCTest records the timeout before continuing.
    case_timeout = ["-test-timeouts-enabled", "YES",
                    "-default-test-execution-time-allowance", "180",
                    "-maximum-test-execution-time-allowance", "180"]
    try:
        boot = ["xcrun", "simctl", "bootstatus", udid, "-b"]
        # A fresh hosted simulator can spend over five minutes migrating its
        # system databases. This allowance is only for cold boot, before tests.
        if bounded_window_run(boot, session / "initial-boot.log", 600, report):
            raise SystemExit("The selected simulator did not become ready within ten minutes.")
        for attempt in (1, 2):
            result = session / f"WindowAttempt{attempt}.xcresult"
            log = session / f"WindowAttempt{attempt}.log"
            args = [*build, "-parallel-testing-enabled", "NO", "-collect-test-diagnostics", "never",
                    *case_timeout,
                    "-resultBundlePath", str(result),
                    *test_filter, "test-without-building"]
            code = bounded_window_run(args, log, 22 * 60, report)
            summary = window_result(result, report)
            transcript = log.read_text(encoding="utf-8")
            if code == 0 and window_tests_passed(transcript, summary):
                for kind in ("summary", "tests"):
                    source = result.with_suffix(f".{kind}.json")
                    if source.exists():
                        shutil.copyfile(source, f"build/CarPlayVideo-{kind}.json")
                report(f"All {sum(map(len, WINDOW_TESTS.values()))} mandatory window tests passed without skips, "
                       "including keyboard, page navigation, video fullscreen and stretch controls.")
                break
            if attempt != 1 or not window_bootstrap_failure(transcript, summary):
                raise SystemExit("Mandatory window tests did not all pass. No application test failure was retried.")
            report("The UI runner crashed before any UI test started. Restarting this simulator once; preserving attempt 1.")
            shutdown = ["xcrun", "simctl", "shutdown", udid]
            if bounded_window_run(shutdown, session / "retry-shutdown.log", 90, report):
                raise SystemExit("Could not shut down the failed simulator cleanly; not retrying tests.")
            if bounded_window_run(boot, session / "retry-boot.log", 300, report):
                raise SystemExit("The restarted simulator did not become ready; not retrying tests.")

        if os.environ.get("CARPLAYVIDEO_LIVE_YOUTUBE_WEB_TEST") != "window":
            report("Hosted checks complete. The optional live website check is disabled.")
            return
        live_result = session / "WindowYouTube.xcresult"
        live_started = time.time()
        live_code = bounded_window_run([
            *build, "-parallel-testing-enabled", "NO", "-collect-test-diagnostics", "never",
            *case_timeout,
            "-resultBundlePath", str(live_result),
            "-only-testing:CarPlayVideoUITests/CarWindowBrowserLiveTests", "test-without-building",
        ], session / "WindowYouTube.log", 8 * 60, report)
        live_summary = window_result(live_result, report)
        if live_summary is not None:
            shutil.copyfile(live_result.with_suffix(".summary.json"), "build/CarPlayVideo-WindowYouTube-summary.json")
        try:
            frames_advanced = verify_live_recording(udid, live_started, report)
        except (ValueError, OSError) as error:
            frames_advanced = False
            report(f"Could not read the YouTube observation: {error}")
        report(f"Public YouTube playback verified in the phone-hosted web controller: {live_code == 0 and frames_advanced}")
        report("Simulator checks finished. External video output requires a compatible vehicle.")
    finally:
        shutil.make_archive("build/CarPlayVideo-TestResults", "zip", session)


def available_iphone(sdk_major, runtime_version=None):
    wanted = tuple(map(int, runtime_version.split("."))) if runtime_version else None
    catalog = json.loads(run("xcrun", "simctl", "list", "devices", "available", "-j",
                             capture_output=True).stdout)
    candidates = []
    for runtime, devices in catalog["devices"].items():
        version = re.search(r"\.iOS-(\d+(?:-\d+)*)$", runtime)
        if version is None:
            continue
        version_tuple = tuple(int(part) for part in version[1].split("-"))
        if wanted and version_tuple[:len(wanted)] != wanted:
            continue
        if not 17 <= version_tuple[0] <= sdk_major:
            continue
        for device in devices:
            if device.get("isAvailable") and device["name"].startswith("iPhone"):
                # Prefer the largest available phone when no device is booted.
                rank = ("Pro Max" in device["name"], version_tuple, device["state"] == "Booted")
                candidates.append((rank, (version_tuple, device["state"] == "Booted", device["udid"])))
    return max(candidates)[1] if candidates else None


def live_frame_progress(rows):
    tapped = False
    baseline = None
    for row in rows:
        if row.get("event") == "tap" and row.get("trustedTap") and row.get("watch"):
            tapped = True
        if row.get("event") != "sample":
            continue
        active_clip = (tapped and row.get("trustedTap") and row.get("watch") and row.get("targetTitle")
                       and row.get("ad") is False and row.get("paused") is False and not row.get("blocked")
                       and not row.get("error") and 17 <= (row.get("duration") or 0) <= 21
                       and (row.get("width") or 0) > 0 and (row.get("height") or 0) > 0)
        if not active_clip or not isinstance(row.get("frames"), int) or not isinstance(row.get("time"), (float, int)):
            baseline = None
            continue
        if baseline is not None:
            elapsed = row["time"] - baseline["time"]
            frames = row["frames"] - baseline["frames"]
            if elapsed > 0.5 and frames >= 3:
                return elapsed, frames
            if elapsed < 0 or frames < 0:
                baseline = None
        if baseline is None:
            baseline = row
    return None


def verify_live_recording(udid, started, report):
    app_id = os.environ.get("APP_BUNDLE_ID", "org.carplayvideo.demo")
    lookup = subprocess.run(["xcrun", "simctl", "get_app_container", udid, app_id, "data"],
                            capture_output=True, text=True)
    if lookup.returncode:
        report("Could not access the tested app's Simulator data container.")
        return False
    recording = Path(lookup.stdout.strip()) / "Library/Caches/CarPlayVideoTrial/youtube-playback.ndjson"
    if not recording.is_file():
        report("No public watch-page playback samples were recorded.")
        return False
    rows = [json.loads(line) for line in recording.read_text(encoding="utf-8").splitlines() if line]
    if not rows or rows[0].get("event") != "start" or rows[0].get("at", 0) < started - 2:
        report("The public watch-page recording is missing its current test launch.")
        return False
    shutil.copyfile(recording, "build/CarPlayVideo-YouTube-playback.ndjson")
    progress = live_frame_progress(rows)
    if progress:
        report(f"Live YouTube watch video advanced {progress[0]:.2f}s and {progress[1]} frames after a trusted tap.")
        return True
    report(f"Trusted tap events: {sum(row.get('event') == 'tap' for row in rows)}. "
           f"Last media observation: {json.dumps(rows[-1])}")
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--xcode-image", default="27.2", help="The Xcode version expected for this run")
    parser.add_argument("--runtime-version", help="Use only this installed iOS runtime, e.g. 27.1")
    parser.add_argument("--trial", choices=("0", "1", "vehicle", "reader", "window"), default="0",
                        help="Run the focused parked-browser suite on iOS 27")
    args = parser.parse_args()
    image = args.xcode_image
    output = Path("build/simulator")
    output.mkdir(parents=True, exist_ok=True)
    report_file = Path("build/CarPlayVideo-Preview.txt")
    report_file.write_text("", encoding="utf-8")

    def report(line):
        print(line, flush=True)
        with report_file.open("a", encoding="utf-8") as stream:
            print(line, file=stream)

    xcode = run("xcodebuild", "-version", capture_output=True, text=True).stdout.strip()
    sdk = run("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version", capture_output=True, text=True).stdout.strip()
    report(f"Requested Xcode image: {image}\n{xcode}\niOS Simulator SDK: {sdk}")
    device = available_iphone(int(sdk.split(".")[0]), args.runtime_version)
    destination = f"platform=iOS Simulator,id={device[2]}" if device else "generic/platform=iOS Simulator"
    build = ["xcodebuild", "-project", "CarPlayVideo.xcodeproj", "-scheme", "CarPlayVideoPreview",
             "-destination", destination, "-derivedDataPath", str(output)]
    report("Building the app, share extension, iPhone UI and CarPlay hosted test bundles.")
    window_session = Path(tempfile.mkdtemp(prefix="window-", dir=output)) if args.trial == "window" else None
    fixture_command = ["xcrun", "swift", "scripts/make-fullscreen-fixture.swift",
                       "Resources/silent-h264.mp4", "TestResources/ParkedVideoFixture/fullscreen-long.mp4"]
    if window_session is not None:
        code = bounded_window_run(fixture_command, window_session / "fullscreen-fixture.log", 180, report)
        if code:
            shutil.make_archive("build/CarPlayVideo-TestResults", "zip", window_session)
            raise SystemExit("The owned continuous fullscreen test fixture could not be prepared.")
    else:
        run(*fixture_command, timeout=180)
    if window_session is not None:
        code = bounded_window_run([*build, "build-for-testing"], window_session / "build-for-testing.log", 10 * 60, report)
        if code:
            shutil.make_archive("build/CarPlayVideo-TestResults", "zip", window_session)
            raise SystemExit("The browser simulator products did not build successfully within ten minutes.")
    else:
        run(*build, "build-for-testing")
    products = output / "Build/Products/Debug-iphonesimulator"
    for bundle in ("CarPlayVideo.app", "CarPlayVideoShare.appex", "CarPlayVideoUITests.xctest", "CarPlayVideoCarPlayTests.xctest"):
        if not any(products.rglob(bundle)):
            raise SystemExit(f"Missing build-for-testing product: {bundle}")
    report("Build-for-testing passed for all four products.")
    if not device:
        report("No supported iPhone simulator installed: iPhone UI and iOS 27 hosted CarPlay tests did not run.")
        if image != "latest" or args.trial != "0":
            raise SystemExit("The pinned CarPlay preview requires an iOS 27 or newer iPhone simulator.")
        return

    version, _, udid = device
    report("Selected iPhone runtime: iOS " + ".".join(map(str, version)))
    test_filter = []
    if version[0] < 27:
        report("iOS 27 CarPlay hosted tests were compiled but cannot run on this runtime.")
        if image != "latest" or args.trial != "0":
            raise SystemExit("The pinned CarPlay preview requires an iOS 27 or newer iPhone simulator.")
        test_filter = ["-only-testing:CarPlayVideoUITests", "-only-testing:CarPlayVideoCarPlayTests/BrowserSessionTests"]
    if args.trial == "1":
        suites = ["CarPlayVideoCarPlayTests/SceneRegistrationTests",
                  "CarPlayVideoCarPlayTests/BrowserSessionTests",
                  "CarPlayVideoCarPlayTests/ParkedBrowserHandoffTests",
                  "CarPlayVideoCarPlayTests/YouTubeWatchPageTests",
                  "CarPlayVideoUITests/BrowserMediaPlaybackTests",
                  "CarPlayVideoUITests/LiveYouTubeInteractionTests"]
        test_filter = [f"-only-testing:{suite}" for suite in suites]
        report("Vehicle trial simulator suites: " + ", ".join(suites))
    elif args.trial == "window":
        ui_suites = {"CarWindowBrowserUITests", "PhoneNavigationTests"}
        suites = [("CarPlayVideoUITests/" if suite in ui_suites else "CarPlayVideoCarPlayTests/") + suite
                  for suite in WINDOW_TESTS]
        test_filter = [f"-only-testing:{suite}" for suite in suites]
        report("Native web controller tests run in an ordinary iPhone window. CarPlay scene activation requires a physical vehicle.")
    elif args.trial in ("vehicle", "reader"):
        suites = ["CarPlayVideoCarPlayTests/SceneRegistrationTests",
                  "CarPlayVideoCarPlayTests/CarWebReaderTests",
                  "CarPlayVideoCarPlayTests/ParkedBrowserHandoffTests",
                  "CarPlayVideoCarPlayTests/VehicleTrialRouteTests",
                  "CarPlayVideoCarPlayTests/VehicleTrialStoreTests",
                  "CarPlayVideoCarPlayTests/VehicleTrialPlayerTests",
                  "CarPlayVideoUITests/VehicleTrialPanelTests"]
        if args.trial == "reader":
            suites.append("CarPlayVideoCarPlayTests/CarWebReaderLiveTests")
        test_filter = [f"-only-testing:{suite}" for suite in suites]
        report("In-car test panel suites: " + ", ".join(suites))
    if args.trial == "window":
        run_window_tests(build, test_filter, udid, window_session, report)
        return
    run("xcrun", "simctl", "bootstatus", udid, "-b")
    session = Path(tempfile.mkdtemp(prefix="smoke-", dir=output))
    result = session / "HomeSmoke.xcresult"
    started = time.time()
    live_verified = False
    try:
        run(*build, "-parallel-testing-enabled", "NO", "-resultBundlePath", str(result),
            *test_filter, "test-without-building")
    except subprocess.CalledProcessError:
        if result.exists():
            shutil.make_archive("build/CarPlayVideo-TestResults", "zip", session, result.name)
        raise
    finally:
        if args.trial == "1":
            try:
                live_verified = verify_live_recording(udid, started, report)
            except (ValueError, OSError) as error:
                report(f"Could not read the public watch-page playback recording: {error}")
        if result.exists():
            for command in ("summary", "tests"):
                details = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", command,
                                          "--path", str(result)], capture_output=True, text=True)
                if details.returncode == 0:
                    Path(f"build/CarPlayVideo-{command}.json").write_text(details.stdout, encoding="utf-8")
                    if command == "summary":
                        report(details.stdout)
    if args.trial != "0":
        summary = json.loads(Path("build/CarPlayVideo-summary.json").read_text(encoding="utf-8"))
        if not summary.get("passedTests") or summary.get("skippedTests"):
            raise SystemExit("The selected simulator suite must execute without skips.")
        shutil.make_archive("build/CarPlayVideo-TestResults", "zip", session, result.name)
        if args.trial == "1" and not live_verified:
            raise SystemExit("Playback of the actual public YouTube video was not verified.")
        report("Simulator checks finished. External video output requires a compatible vehicle.")
        return
    attachments = session / "attachments"
    run("xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
        "--output-path", str(attachments))
    manifest = json.loads((attachments / "manifest.json").read_text())
    for name in ("CarPlayVideo-Home", "CarPlayVideo-Discover", "CarPlayVideo-Browser"):
        matches = [attachment for case in manifest for attachment in case["attachments"]
                   if name in attachment["suggestedHumanReadableName"]]
        if len(matches) != 1:
            raise SystemExit(f"Expected one screenshot named {name}.")
        shutil.copyfile(attachments / matches[0]["exportedFileName"], f"build/{name}.png")
    report("Passed: iPhone UI tests." if test_filter else "Passed: iPhone UI and iOS 27 hosted CarPlay tests.")
    report("A physical CarPlay display and real vehicle playback were outside this simulator run.")


if __name__ == "__main__":
    main()
