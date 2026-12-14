import XCTest

class CarWindowBrowserTestCase: XCTestCase {
    @MainActor
    func tap(_ identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 12), identifier, file: file, line: line)
        XCTAssertTrue(button.isHittable, identifier, file: file, line: line)
        button.tap()
    }

    @MainActor
    func launchBrowser(arguments: [String] = [], autoFocus: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-test-window-browser", "-carBrowser.autoVideoFocus", autoFocus ? "YES" : "NO"] + arguments
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        tap("carWindow.parked", in: app)
        return app
    }

    @MainActor
    func openFixtureWithKeyboard(address: String = "car.test", observeYouTube: Bool = false,
                                 autoFocus: Bool = false) -> XCUIApplication {
        var arguments = ["-test-bundled-web-video"]
        if observeYouTube { arguments.append("-observe-youtube-playback") }
        let app = launchBrowser(arguments: arguments, autoFocus: autoFocus)
        tap("carWindow.address", in: app)
        let clear = app.buttons["carWindow.keyboard.clear"]
        if clear.exists && clear.isEnabled { clear.tap() }
        for character in address {
            tap("carWindow.key." + String(character), in: app)
        }
        let typed = app.buttons["carWindow.keyboard.value"]
        XCTAssertTrue(typed.isHittable)
        XCTAssertEqual(typed.value as? String, address)
        tap("carWindow.keyboard.submit", in: app)
        return app
    }

    enum FixtureLink: String {
        case localVideo = "Yerel test videosu"
        case youTube = "YouTube izleme sayfası"

        // The fixture uses a 16-point body margin and two padded block anchors.
        var centerY: CGFloat { (self == .localVideo ? 44 : 100) * 0.5 }
    }

    @MainActor
    func reportFixtureFailure(_ description: String, in app: XCUIApplication,
                              file: StaticString = #filePath, line: UInt = #line) {
        let address = app.buttons["carWindow.address"]
        let location = address.exists ? address.value as? String ?? address.label : "(no address control)"
        let retryVisible = app.buttons["carWindow.retry"].exists
        let visibleErrors = retryVisible ? app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ") : ""
        let hierarchy = app.debugDescription
        let attachment = XCTAttachment(string: hierarchy)
        attachment.name = "Phone browser accessibility hierarchy"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("\(description) Browser: \(location). Retry visible: \(retryVisible). \(visibleErrors)\n\(hierarchy.prefix(4000))",
                file: file, line: line)
    }

    @MainActor
    func tapFixtureLink(_ target: FixtureLink, in app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let address = app.buttons["carWindow.address"]
        let loaded = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND value ENDSWITH %@",
                                 "Bağlantı denemesi", "file://", "/window-links.html")
        let document = XCTNSPredicateExpectation(predicate: loaded, object: address)
        guard XCTWaiter.wait(for: [document], timeout: 45) == .completed else {
            reportFixtureFailure("The typed address did not load the bundled link document.", in: app, file: file, line: line)
            return false
        }
        let web = app.webViews.firstMatch
        let link = web.links.matching(NSPredicate(format: "label == %@", target.rawValue)).firstMatch
        if link.waitForExistence(timeout: 6), link.isHittable {
            link.tap()
            return true
        }
        guard web.exists, web.isHittable, web.frame.width > 32, web.frame.height > target.centerY else {
            reportFixtureFailure("The verified document has no visible surface for \(target.rawValue).",
                                 in: app, file: file, line: line)
            return false
        }
        web.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: web.frame.width / 2, dy: target.centerY)).tap()
        return true
    }
}

final class CarWindowBrowserUITests: CarWindowBrowserTestCase {
    @MainActor
    func testParkConfirmationShowsShortcutsAndGoogleSearchUsesCarKeyboard() {
        let app = launchBrowser()
        let youtube = app.buttons["carWindow.shortcut.youtube"]
        XCTAssertTrue(youtube.waitForExistence(timeout: 12), "Park confirmation did not open the site catalog.")
        XCTAssertTrue(app.staticTexts["carWindow.section.video"].exists)
        XCTAssertTrue(app.buttons["carWindow.address"].isHittable)
        XCTAssertFalse(app.buttons["carWindow.browser"].exists, "The old extra browser menu is still shown.")

        let google = app.buttons["carWindow.shortcut.google"]
        let catalog = app.scrollViews["carWindow.home.catalog"]
        for _ in 0..<8 {
            if google.exists && google.isHittable { break }
            XCTAssertTrue(catalog.exists, "The shortcut catalog cannot be scrolled.")
            catalog.swipeUp()
        }
        tap("carWindow.shortcut.google", in: app)
        XCTAssertTrue(app.buttons["carWindow.keyboard.submit"].exists,
                      "The Google shortcut did not open the existing car keyboard.")
        let clear = app.buttons["carWindow.keyboard.clear"]
        if clear.exists && clear.isEnabled { clear.tap() }
        for character in "test" { tap("carWindow.key." + String(character), in: app) }
        XCTAssertEqual(app.buttons["carWindow.keyboard.value"].value as? String, "test")
        tap("carWindow.keyboard.submit", in: app)

        let address = app.buttons["carWindow.address"]
        let destination = NSPredicate { object, _ in
            guard let control = object as? XCUIElement, control.exists,
                  let value = control.value as? String,
                  let location = value.components(separatedBy: " · ").last,
                  var target = URLComponents(string: location), target.scheme == "https",
                  ["google.com", "www.google.com"].contains(target.host?.lowercased() ?? "") else { return false }
            // Shared cloud IPs can receive a Google CAPTCHA redirect. Its destination
            // proves the requested search without asserting third-party page content.
            if target.path.hasPrefix("/sorry") {
                guard let original = target.queryItems?.first(where: { $0.name == "continue" })?.value,
                      let redirected = URLComponents(string: original) else { return false }
                target = redirected
            }
            return target.scheme == "https" && ["google.com", "www.google.com"].contains(target.host?.lowercased() ?? "") &&
                target.path == "/search" && target.queryItems?.contains(where: { $0.name == "q" && $0.value == "test" }) == true
        }
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: destination, object: address)], timeout: 30) == .completed else {
            return reportFixtureFailure("The car keyboard did not open the requested Google search inside CarPlayVideo.", in: app)
        }
        XCTAssertFalse(app.buttons["carWindow.keyboard.submit"].exists)
        XCTAssertTrue(app.webViews.firstMatch.exists)
        XCTAssertEqual(app.state, .runningForeground)
        print("CARPLAYVIDEO_WINDOW_GOOGLE_SEARCH \(address.value as? String ?? address.label)")
        tap("carWindow.home", in: app)
        XCTAssertTrue(app.buttons["carWindow.shortcut.youtube"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["carWindow.address"].isHittable)
        XCTAssertTrue(app.scrollViews["carWindow.home.catalog"].exists)
        XCTAssertFalse(app.webViews.firstMatch.exists, "Home left the previous page attached.")
        tap("carWindow.mode", in: app)
        XCTAssertTrue(app.buttons["carWindow.parked"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["carWindow.address"].exists)
        XCTAssertFalse(app.buttons["carWindow.shortcut.youtube"].exists)
    }

    @MainActor
    private func verifyFullscreen(mode: String, label: String, centerY: CGFloat, result: String) {
        let app = openFixtureWithKeyboard(address: mode == "native" ? "youtu.be/full" : "full.test")
        let address = app.buttons["carWindow.address"]
        func waitForTitle(_ title: String, timeout: TimeInterval) -> Bool {
            let text = NSPredicate(format: "exists == true AND value CONTAINS %@", title)
            return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: text, object: address)],
                                  timeout: timeout) == .completed
        }
        let loaded = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND value ENDSWITH %@",
                                 "Tam ekran testi hazır", "file://", "/fullscreen.html")
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: address)], timeout: 45) == .completed else {
            return reportFixtureFailure("The typed fullscreen fixture did not load.", in: app)
        }
        func tapHTMLControl(_ text: String, at y: CGFloat) {
            let control = app.webViews.firstMatch.buttons[text].firstMatch
            if control.waitForExistence(timeout: 6), control.isHittable {
                control.tap()
            } else {
                // The verified fixture has three full-width 56-point controls.
                let web = app.webViews.firstMatch
                let renderedY = y * 0.5
                XCTAssertTrue(web.exists && web.isHittable && web.frame.height > renderedY)
                web.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: web.frame.width / 2, dy: renderedY)).tap()
            }
        }
        tapHTMLControl("Videoyu başlat", at: 28)
        guard waitForTitle("Tam ekran öncesi video oynuyor", timeout: 20) else {
            return reportFixtureFailure("The video did not advance before the fullscreen touch.", in: app)
        }
        tapHTMLControl(label, at: centerY)
        guard waitForTitle(result, timeout: 60) else {
            return reportFixtureFailure("\(mode) fullscreen did not meet its required video progression.", in: app)
        }
        XCTAssertEqual(app.state, .runningForeground)
        print("CARPLAYVIDEO_WINDOW_FULLSCREEN \(mode) \(address.value as? String ?? address.label)")
        if mode == "native" {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "Native fullscreen after verified media progression"
            attachment.lifetime = .keepAlways
            add(attachment)
            // Cleanup only: this test makes no claim about native AVKit dismissal.
            app.terminate()
        } else {
            XCTAssertTrue(address.isHittable, "The browser toolbar did not return after fullscreen.")
        }
    }

    @MainActor
    func testElementFullscreenPreservesVideoAndReturnsToPage() {
        verifyFullscreen(mode: "element", label: "Öğeyi tam ekran yap", centerY: 84,
                         result: "Öğe tam ekran ve dönüş geçti")
    }

    @MainActor
    func testNativeVideoFullscreenPreservesPlayback() {
        verifyFullscreen(mode: "native", label: "Yerel oynatıcıyı büyüt", centerY: 140,
                         result: "Yerel tam ekran oynatma geçti")
    }

    @MainActor
    func testStretchButtonFillsVideoAndRestoresPlayback() {
        verifyStretch(inFrame: false)
    }

    @MainActor
    func testStretchButtonFillsIframeVideoAndRestoresPlayback() {
        verifyStretch(inFrame: true)
    }

    @MainActor
    private func verifyStretch(inFrame: Bool) {
        let app = openFixtureWithKeyboard(address: inFrame ? "frame.test" : "fit.test")
        let address = app.buttons["carWindow.address"]
        func waitForTitle(_ title: String, on control: XCUIElement, timeout: TimeInterval) -> Bool {
            let text = NSPredicate(format: "exists == true AND value CONTAINS %@", title)
            return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: text, object: control)],
                                  timeout: timeout) == .completed
        }
        let loaded = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND value ENDSWITH %@",
                                 inFrame ? "Iframe Esnetme testi hazır" : "Esnetme testi hazır", "file://",
                                 inFrame ? "/stretch-frame.html" : "/stretch.html")
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: address)], timeout: 45) == .completed else {
            return reportFixtureFailure("The typed stretch fixture did not load.", in: app)
        }
        let play = app.webViews.firstMatch.buttons["Videoyu başlat"].firstMatch
        if play.waitForExistence(timeout: 6), play.isHittable {
            play.tap()
        } else {
            let web = app.webViews.firstMatch
            let playY: CGFloat = (inFrame ? 80 : 28) * 0.5
            XCTAssertTrue(web.exists && web.isHittable && web.frame.height > playY)
            web.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: web.frame.width / 2, dy: playY)).tap()
        }
        guard waitForTitle("Esnetme öncesi video oynuyor", on: address, timeout: 20) else {
            return reportFixtureFailure("The video did not advance before the native stretch button.", in: app)
        }
        tap("carWindow.fillVideo", in: app)
        let restore = app.buttons["carWindow.restoreVideo"]
        guard waitForTitle("Esnetilmiş video ilerledi", on: restore, timeout: 25) else {
            let state = restore.exists ? restore.value as? String ?? restore.label : "(no restore control)"
            return reportFixtureFailure("The video did not fill the viewport and advance frames. Focus: \(state)", in: app)
        }
        XCTAssertTrue((restore.value as? String ?? "").contains("\"rewriteRecovered\":true"),
                      "The fixture did not recover from the responsive player's inline style overwrite.")
        tap("carWindow.restoreVideo", in: app)
        // Cloud XCTest can spend several seconds per accessibility snapshot after
        // resizing the web view. Keep the same geometry/playback proof and allow
        // its bounded fixture watchdog to report before the native wait expires.
        guard waitForTitle("Video boyutu geri döndü", on: address, timeout: 45) else {
            return reportFixtureFailure("The original video size and playing frames did not return.", in: app)
        }
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(address.isHittable)
        print("CARPLAYVIDEO_WINDOW_STRETCH iframe=\(inFrame) \(address.value as? String ?? address.label)")
    }

    @MainActor
    private func waitForFixtureTitle(_ title: String, on control: XCUIElement,
                                     timeout: TimeInterval = 25) -> Bool {
        let match = NSPredicate(format: "exists == true AND value CONTAINS %@", title)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: match, object: control)],
                             timeout: timeout) == .completed
    }

    @MainActor
    private func tapHTMLFixtureControl(_ title: String, cssY: CGFloat, in app: XCUIApplication) {
        let web = app.webViews.firstMatch
        let control = web.buttons[title].firstMatch
        if control.waitForExistence(timeout: 4), control.isHittable {
            control.tap()
        } else {
            let renderedY = cssY * 0.5
            XCTAssertTrue(web.exists && web.isHittable && web.frame.height > renderedY)
            web.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: web.frame.width / 2, dy: renderedY)).tap()
        }
    }

    @MainActor
    private func openYouTubeControlsFixture(autoFocus: Bool) -> XCUIApplication {
        let app = openFixtureWithKeyboard(address: "yt.test", autoFocus: autoFocus)
        let address = app.buttons["carWindow.address"]
        XCTAssertTrue(waitForFixtureTitle("YT kontrol denemesi hazır", on: address, timeout: 45))
        XCTAssertTrue((address.value as? String ?? "").hasSuffix("/youtube-controls.html"))
        return app
    }

    @MainActor
    private func verifyYouTubeFixtureFilledAndRestored(in app: XCUIApplication) {
        let restore = app.buttons["carWindow.restoreVideo"]
        guard waitForFixtureTitle("YT video alanı doldu", on: restore) else {
            return reportFixtureFailure("The local YouTube-shaped player did not fill the viewport with advancing frames.", in: app)
        }
        XCTAssertTrue(restore.isHittable)
        XCTAssertFalse(app.buttons["carWindow.address"].isHittable, "The native toolbar still occupies video space.")
        XCTAssertFalse(app.buttons["carWindow.tab.home"].isHittable, "The section bar still occupies fullscreen video space.")
        tap("carWindow.restoreVideo", in: app)
        let address = app.buttons["carWindow.address"]
        guard waitForFixtureTitle("YT örnek sayfaya döndü", on: address) else {
            return reportFixtureFailure("Restoring the local player did not retain media frames and its original style.", in: app)
        }
        XCTAssertTrue(address.isHittable)
        XCTAssertTrue(app.buttons["carWindow.tab.browser"].isHittable)
        XCTAssertEqual(app.state, .runningForeground)
        print("CARPLAYVIDEO_YOUTUBE_DOM_FIXTURE \(address.value as? String ?? address.label)")
    }

    @MainActor
    func testYouTubeStyleSearchOpensCarKeyboardAndNavigatesResults() {
        let app = openFixtureWithKeyboard(address: "search.test")
        let address = app.buttons["carWindow.address"]
        XCTAssertTrue(waitForFixtureTitle("Araç arama denemesi hazır", on: address, timeout: 45))
        XCTAssertTrue((address.value as? String ?? "").hasSuffix("/car-search.html"))
        XCTAssertFalse(app.buttons["carWindow.youtube"].exists, "The removed YouTube home toolbar button is still present.")
        tapHTMLFixtureControl("Search", cssY: 28, in: app)
        XCTAssertTrue(app.buttons["carWindow.keyboard.submit"].waitForExistence(timeout: 8))
        for character in "cat" { tap("carWindow.key." + String(character), in: app) }
        XCTAssertEqual(app.buttons["carWindow.keyboard.value"].value as? String, "cat")
        tap("carWindow.keyboard.submit", in: app)
        let destination = NSPredicate { object, _ in
            guard let control = object as? XCUIElement, control.exists,
                  let location = (control.value as? String)?.components(separatedBy: " · ").last,
                  let target = URLComponents(string: location), target.scheme == "https",
                  ["m.youtube.com", "www.youtube.com", "youtube.com"].contains(target.host ?? "") else { return false }
            return target.path == "/results" && target.queryItems?.contains(where: {
                $0.name == "search_query" && $0.value == "cat"
            }) == true
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: destination, object: address)], timeout: 30),
                       .completed, address.value as? String ?? address.label)
        XCTAssertFalse(app.buttons["carWindow.keyboard.submit"].exists)
        XCTAssertTrue(app.webViews.firstMatch.exists)
    }

    @MainActor
    func testTappedWebVideoToFreshYouTubeEntryPlaysWithSoundEnabled() {
        let app = launchBrowser(arguments: ["-test-bundled-web-video", "-test-audible-youtube-entry"])
        let address = app.buttons["carWindow.address"]
        func playPage(_ title: String, file: String) {
            let loaded = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND value ENDSWITH %@",
                                     title + " hazır", "file://", "/" + file + ".html")
            let document = XCTNSPredicateExpectation(predicate: loaded, object: address)
            guard XCTWaiter.wait(for: [document], timeout: 45) == .completed else {
                return reportFixtureFailure("Could not load the expected local document \(file).", in: app)
            }
            tapHTMLFixtureControl("Videoyu başlat", cssY: 44, in: app)
            guard waitForFixtureTitle(title + " oynuyor", on: address) else {
                return reportFixtureFailure("Tapped video did not advance with sound enabled on \(file).", in: app)
            }
        }

        tap("carWindow.shortcut.vimeo", in: app)
        playPage("İlk sayfa", file: "handoff-source")

        // Follow the top-level link with the first video still playing. Only the
        // fresh tab's open() can map its YouTube destination to the second file.
        let web = app.webViews.firstMatch
        let link = web.links.matching(NSPredicate(format: "label == %@", "YouTube’a geç")).firstMatch
        if link.waitForExistence(timeout: 4), link.isHittable {
            link.tap()
        } else {
            let centerY: CGFloat = (88 + 44) * 0.5
            guard web.exists, web.isHittable, web.frame.height > centerY else {
                return reportFixtureFailure("The first page has no tappable link.", in: app)
            }
            web.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: web.frame.width / 2, dy: centerY)).tap()
        }
        playPage("İkinci sayfa", file: "handoff-target")
        tap("carWindow.back", in: app)
        XCTAssertTrue(app.scrollViews["carWindow.home.catalog"].waitForExistence(timeout: 10),
                      "The new tab kept the previous page in its back history.")
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    @MainActor
    func testYouTubeStyleFullscreenFillsVideoWithoutAutomaticOptIn() {
        let app = openYouTubeControlsFixture(autoFocus: false)
        tapHTMLFixtureControl("Videoyu başlat", cssY: 28, in: app)
        let address = app.buttons["carWindow.address"]
        XCTAssertTrue(waitForFixtureTitle("YT örnek video oynuyor", on: address),
                      "Explicitly disabled automatic fullscreen did not remain inline for three seconds with advancing frames.")
        XCTAssertTrue(address.isHittable)
        XCTAssertFalse(app.buttons["carWindow.restoreVideo"].exists)
        tapHTMLFixtureControl("Tam ekran", cssY: 84, in: app)
        verifyYouTubeFixtureFilledAndRestored(in: app)
    }

    @MainActor
    func testYouTubeAutomaticFillSkipsKnownAdUntilFreshPlayGesture() {
        let app = openYouTubeControlsFixture(autoFocus: true)
        tapHTMLFixtureControl("Reklamı etkinleştir", cssY: 392, in: app)
        tapHTMLFixtureControl("Videoyu başlat", cssY: 28, in: app)
        let address = app.buttons["carWindow.address"]
        XCTAssertTrue(waitForFixtureTitle("YT reklamı sayfada oynuyor", on: address),
                      "Known-ad playback must stay inline while media frames advance.")
        XCTAssertFalse(app.buttons["carWindow.restoreVideo"].exists)
        tapHTMLFixtureControl("Reklamı kaldır", cssY: 392, in: app)
        XCTAssertTrue(waitForFixtureTitle("YT reklam sonrası sayfada", on: address),
                      "Clearing an ad marker must not by itself expand the current video.")
        XCTAssertFalse(app.buttons["carWindow.restoreVideo"].exists)
        tapHTMLFixtureControl("Videoyu duraklat", cssY: 28, in: app)
        XCTAssertTrue(waitForFixtureTitle("YT örnek duraklatıldı", on: address))
        tapHTMLFixtureControl("Videoyu başlat", cssY: 28, in: app)
        verifyYouTubeFixtureFilledAndRestored(in: app)
    }

    @MainActor
    func testPhoneLandingKeepsBrowserAndAdvancedToolsReachable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-carBrowser.autoVideoFocus", "NO"]
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        XCTAssertTrue(app.buttons["discover.browser"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["discover.shortcut.youtube"].exists)
        XCTAssertFalse(app.buttons["discover.parkedBrowser"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["discover.vehicleTrials"].firstMatch.exists)
        app.buttons["discover.browser"].tap()
        XCTAssertTrue(app.buttons["browser.shortcut.youtube"].waitForExistence(timeout: 10))
        app.buttons["browser.close"].tap()
        let landing = app.buttons["discover.browser"]
        let returned = NSPredicate(format: "exists == true AND hittable == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: returned, object: landing)], timeout: 12),
                       .completed, "Closing the browser did not return to the phone landing page.\n\(app.debugDescription)")
        app.openAdvancedPhoneTools()
        XCTAssertTrue(app.buttons["discover.parkedBrowser"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["discover.vehicleTrials"].firstMatch.exists)
    }

    @MainActor
    func testPublicW3CLinkNavigatesToSecondDocumentInPhoneHostedBrowser() {
        let app = launchBrowser()
        let entry = "www.w3.org/History/19921103-hypertext/hypertext/WWW/TheProject.html"
        tap("carWindow.address", in: app)
        var symbols = false
        var uppercase = false
        for character in entry {
            let needsSymbols = character.isNumber || character == "-"
            if symbols != needsSymbols {
                tap("carWindow.keyboard.symbols", in: app)
                symbols = needsSymbols
            }
            if !symbols && uppercase != character.isUppercase {
                tap("carWindow.keyboard.shift", in: app)
                uppercase = character.isUppercase
            }
            tap("carWindow.key." + String(character), in: app)
        }
        tap("carWindow.keyboard.submit", in: app)
        let address = app.buttons["carWindow.address"]
        func displays(title: String, url: String) -> Bool {
            let page = NSPredicate(format: "value CONTAINS[c] %@ AND value CONTAINS %@", title, url)
            let expectation = XCTNSPredicateExpectation(predicate: page, object: address)
            return XCTWaiter.wait(for: [expectation], timeout: 40) == .completed
        }
        let site = "https://www.w3.org/History/19921103-hypertext/hypertext/WWW/"
        XCTAssertTrue(displays(title: "The World Wide Web project", url: site + "TheProject.html"),
                      "First W3C document did not load. Browser: \(address.value as? String ?? address.label)")
        let link = app.webViews.firstMatch.links.matching(NSPredicate(format: "label ==[c] %@", "hypermedia")).firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10) && link.isHittable, "The rendered W3C link was not tappable.")
        link.tap()
        XCTAssertTrue(displays(title: "What is Hypertext?", url: site + "WhatIs.html"),
                      "The real W3C link did not open its document. Browser: \(address.value as? String ?? address.label)")
        print("CARPLAYVIDEO_WINDOW_W3C_LINK \(address.value as? String ?? address.label)")
    }

    @MainActor
    func testAddressKeysRealPageLinkAndTappedVideoAdvanceInPhoneHostedBrowser() throws {
        let app = openFixtureWithKeyboard()
        guard tapFixtureLink(.localVideo, in: app) else { return }

        let address = app.buttons["carWindow.address"]
        func waitForTitle(_ title: String, timeout: TimeInterval) -> Bool {
            let text = NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", title, title)
            return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: text, object: address)],
                                  timeout: timeout) == .completed
        }
        guard waitForTitle("Test videosu hazır", timeout: 30) else {
            return reportFixtureFailure("The real anchor did not navigate to the video document.", in: app)
        }
        let play = app.buttons["Test videosunu oynat"].firstMatch
        if play.exists && play.isHittable {
            play.tap()
        } else {
            // This verified fixture's play control occupies the top 35% of its rendered page.
            let web = app.webViews.firstMatch
            XCTAssertTrue(web.exists && web.isHittable)
            web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
        }
        guard waitForTitle("Video kareleri oynatıldı", timeout: 18) else {
            let state = address.value as? String ?? address.label
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = "Phone host after real HTML play tap"
            attachment.lifetime = .keepAlways
            add(attachment)
            return XCTFail("WebKit did not report advancing media time and decoded frames. \(state)")
        }
        XCTAssertEqual(app.state, .runningForeground)
    }
}

final class CarWindowBrowserLiveTests: CarWindowBrowserTestCase {
    @MainActor
    func testPublicYouTubeWatchPageTapForHostObservation() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CARPLAYVIDEO_LIVE_YOUTUBE_WEB_TEST"] == "window")
        let app = openFixtureWithKeyboard(observeYouTube: true)
        guard tapFixtureLink(.youTube, in: app) else { return }
        let controls = app.webViews.firstMatch.buttons.matching(NSPredicate(
            format: "label MATCHES[c] %@", #"^(play|play video|oynat|videoyu oynat)( \(k\))?$"#
        ))
        guard controls.firstMatch.waitForExistence(timeout: 35),
              let play = controls.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            return XCTFail("The public YouTube page did not expose a tappable Play control. Check the watch-page recording for consent, network or playback restrictions.")
        }
        let start = Date().timeIntervalSince1970
        play.tap()
        print("CARPLAYVIDEO_UI_PLAY_TAP \(start) \(Date().timeIntervalSince1970)")
        // WebKit records its actual public media counters separately. The host validates
        // progression without making accessibility requests to the busy YouTube page.
        try await Task.sleep(for: .seconds(28))
    }
}
