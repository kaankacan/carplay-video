import XCTest

final class LiveYouTubeInteractionTests: XCTestCase {
    @MainActor
    func testTapPublicWatchVideoForHostMeasurement() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CARPLAYVIDEO_LIVE_YOUTUBE_WEB_TEST"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-observe-youtube-playback")
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        app.openAdvancedPhoneTools()
        let parked = app.buttons["discover.parkedBrowser"]
        XCTAssertTrue(parked.waitForExistence(timeout: 12))
        parked.tap()
        let confirm = app.buttons["Evet, park halindeyim"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let address = app.buttons["browser.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        let field = app.textFields["browser.address.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let clear = app.buttons["Adresi temizle"]
        if clear.exists { clear.tap() }
        field.tap()
        field.typeText("https://m.youtube.com/watch?v=jNQXAC9IVRw\n")

        let web = app.webViews.firstMatch
        let playControls = web.buttons.matching(NSPredicate(
            format: "label MATCHES[c] %@", #"^(play|play video|oynat|videoyu oynat)( \(k\))?$"#
        ))
        guard playControls.firstMatch.waitForExistence(timeout: 35),
              let play = playControls.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            return XCTFail("No visible YouTube Play control; the watch-page observations identify availability and blocks.")
        }
        let start = Date().timeIntervalSince1970
        play.tap()
        let end = Date().timeIntervalSince1970
        print("CARPLAYVIDEO_UI_PLAY_TAP \(start) \(end)")
        let tap = XCTAttachment(string: "Play tap started at \(start) and returned at \(end) (Unix seconds).")
        tap.name = "Trusted Play tap timing"
        tap.lifetime = .keepAlways
        add(tap)
        // The host checks the app-container NDJSON for advancing frames after this physical input.
        // Avoid further accessibility queries against a busy WebKit media document.
        try await Task.sleep(for: .seconds(28))
    }
}
