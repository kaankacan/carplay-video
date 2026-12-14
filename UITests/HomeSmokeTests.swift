import XCTest

extension XCUIApplication {
    @MainActor
    func openLibraryTab() {
        let tab = buttons["Ana Sayfa"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 12), debugDescription)
        tab.tap()
        let library = buttons["phone.library"]
        for _ in 0..<3 where !library.isHittable { swipeUp() }
        XCTAssertTrue(library.waitForExistence(timeout: 8), debugDescription)
        XCTAssertTrue(library.isHittable, debugDescription)
        library.tap()
        XCTAssertTrue(buttons["library.addLink"].waitForExistence(timeout: 8), debugDescription)
    }
}

final class HomeSmokeTests: XCTestCase {
    @MainActor
    func testHomeAndLinkSheet() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        app.openLibraryTab()

        let addLink = app.buttons["library.addLink"].firstMatch
        XCTAssertTrue(addLink.waitForExistence(timeout: 20))
        XCTAssertEqual(app.state, .runningForeground)

        let home = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        home.name = "CarPlayVideo-Home"
        home.lifetime = .keepAlways
        add(home)

        addLink.tap()
        XCTAssertTrue(app.buttons["Vazgeç"].waitForExistence(timeout: 5))
    }
}
