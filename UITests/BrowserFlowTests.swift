import XCTest

final class BrowserFlowTests: XCTestCase {
    @MainActor
    func testOpenYouTubeFromDiscoverAndReturnToShortcuts() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        let browser = app.buttons["discover.browser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 12))
        capture(app, named: "CarPlayVideo-Discover")
        browser.tap()

        let youtube = app.buttons["browser.shortcut.youtube"]
        let shortcuts = app.scrollViews["browser.home"].firstMatch
        XCTAssertTrue(shortcuts.waitForExistence(timeout: 8))
        capture(app, named: "CarPlayVideo-Browser")
        for _ in 0..<5 where !youtube.isHittable { shortcuts.swipeUp() }
        XCTAssertTrue(youtube.isHittable)
        youtube.tap()
        let address = app.buttons["browser.address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertTrue(address.label.contains("youtube.com"), address.label)
        XCTAssertEqual(app.staticTexts["browser.title"].label, "YouTube")
        XCTAssertEqual(app.state, .runningForeground)

        app.buttons["browser.close"].tap()
        XCTAssertEqual(app.staticTexts["browser.title"].label, "Tarayıcı")
        app.buttons["browser.tabs"].tap()
        app.buttons["browser.newTab"].tap()
        XCTAssertEqual(app.buttons["browser.tabs"].label, "Sekmeler, 2")
        app.buttons["browser.close"].tap()
        XCTAssertTrue(browser.waitForExistence(timeout: 5))
    }

    @MainActor
    private func capture(_ app: XCUIApplication, named name: String) {
        let image = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
