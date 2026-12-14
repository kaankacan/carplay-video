import XCTest

final class LibraryFlowTests: XCTestCase {
    @MainActor
    func testSaveReopenAndPlayYouTubeLink() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        app.openLibraryTab()
        app.buttons["library.addLink"].tap()
        let url = app.textFields["link.url"]
        XCTAssertTrue(url.waitForExistence(timeout: 8), app.debugDescription)
        url.tap()
        url.typeText("https://youtu.be/3qpX2gHcSkY")
        let save = app.buttons["link.save"]
        XCTAssertTrue(save.isEnabled, app.debugDescription)
        save.tap()

        let item = app.buttons.matching(identifier: "library.item").firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        app.openLibraryTab()
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        item.tap()
        XCTAssertTrue(app.staticTexts["AirPlay çıkışı"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["YouTube’da izle"].waitForExistence(timeout: 8), app.debugDescription)
    }

    @MainActor
    func testBundledVideoOpensWithoutNetwork() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        app.openLibraryTab()
        let sample = app.buttons["library.sample"]
        if sample.exists {
            sample.tap()
        } else {
            app.buttons["CarPlayVideo menüsü"].tap()
            app.buttons["Görüntü ve ses testi"].tap()
        }
        XCTAssertTrue(app.staticTexts["AirPlay çıkışı"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Video bulunamadı"].exists)
    }
}
