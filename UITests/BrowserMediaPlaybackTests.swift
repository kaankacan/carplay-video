import XCTest

final class BrowserMediaPlaybackTests: XCTestCase {
    @MainActor
    func testVisibleWebVideoDecodesFramesAfterUserTap() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments.append("-test-bundled-web-video")
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        app.openAdvancedPhoneTools()
        let browser = app.buttons["discover.parkedBrowser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 12))
        browser.tap()
        let confirm = app.buttons["Evet, park halindeyim"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.descendants(matching: .any)["browser.airplay"].firstMatch.waitForExistence(timeout: 5))
        let address = app.buttons["browser.address"]
        address.tap()
        let field = app.textFields["browser.address.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let clear = app.buttons["Adresi temizle"]
        if clear.exists { clear.tap() }
        field.tap()
        let fixtureURL = "https://carplayvideo-test.invalid/video"
        field.typeText(fixtureURL)
        XCTAssertEqual(field.value as? String, fixtureURL, "Address bar did not contain the fixture URL.")
        field.typeText("\n")

        let title = app.staticTexts["browser.title"]
        func waitForTitle(_ value: String, timeout: TimeInterval) -> Bool {
            let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", value), object: title)
            return XCTWaiter.wait(for: [match], timeout: timeout) == .completed
        }
        func recordState() {
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Parked browser at failed playback step"
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        guard waitForTitle("Test videosu hazır", timeout: 12) else {
            recordState()
            return XCTFail("Fixture document did not load. Browser title: \(title.label); address: \(address.label)")
        }
        let play = app.buttons["Test videosunu oynat"].firstMatch
        if play.exists && play.isHittable {
            play.tap()
        } else {
            // The fixture's visible play button fills the top 35% of the verified document.
            let page = app.webViews.firstMatch
            let surface = page.exists ? page : app.descendants(matching: .any)["browser.page"].firstMatch
            XCTAssertTrue(surface.exists)
            surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
        }
        guard waitForTitle("Video kareleri oynatıldı", timeout: 15) else {
            recordState()
            let state = title.label
            let metrics = XCTAttachment(string: state)
            metrics.name = "HTML video media clock and raw frame counters"
            metrics.lifetime = .keepAlways
            add(metrics)
            return XCTFail("Expected advancing media time and observed video frames after a trusted tap. WebKit: \(state)")
        }
        XCTAssertEqual(app.state, .runningForeground)
    }
}
