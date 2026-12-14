import XCTest

final class PhoneNavigationTests: XCTestCase {
    @MainActor
    func testPrivacyDetailsDescribeLocalStorageAndWebsiteRequests() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let settings = app.buttons["phone.settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let privacy = app.descendants(matching: .any)["settings.privacy"].firstMatch
        XCTAssertTrue(app.switches["settings.autoVideoFocus"].firstMatch.waitForExistence(timeout: 6))
        for _ in 0..<4 where !privacy.isHittable { app.swipeUp() }
        XCTAssertTrue(privacy.isHittable)
        privacy.tap()
        XCTAssertTrue(app.staticTexts["privacy.library"].firstMatch.waitForExistence(timeout: 6))
        let web = app.staticTexts["privacy.web"].firstMatch
        for _ in 0..<3 where !web.exists { app.swipeUp() }
        XCTAssertTrue(web.waitForExistence(timeout: 6))
    }

    @MainActor
    func testLocalizedAppTabs() {
        continueAfterFailure = false
        let locales = [
            ("tr", "tr_TR", "Ana Sayfa", "Tarayıcı", "Yayınla", "Görüntü kaydedilmez veya internete yüklenmez."),
            ("en-US", "en_US", "Home", "Browser", "Cast", "Your screen is not saved or uploaded."),
            ("de-DE", "de_DE", "Start", "Browser", "Spiegeln", "Dein Bildschirm wird weder gespeichert noch hochgeladen."),
            ("es-ES", "es_ES", "Inicio", "Navegador", "Transmitir", "La pantalla no se guarda ni se sube a internet."),
            ("fr-FR", "fr_FR", "Accueil", "Navigateur", "Diffuser", "L’écran n’est ni enregistré ni envoyé en ligne."),
            ("it", "it_IT", "Home", "Browser", "Trasmetti", "Lo schermo non viene salvato né caricato online."),
            ("pt-BR", "pt_BR", "Início", "Navegador", "Transmitir", "A tela não é salva nem enviada à internet.")
        ]
        for (locale, region, home, browser, cast, privacyTip) in locales {
            let app = XCUIApplication()
            let language = locale == "pt-BR" ? locale : String(locale.prefix(2))
            // An empty JSON array in the launch argument domain masks any saved
            // bookmarks for this process without changing persistent defaults.
            app.launchArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", region,
                                   "-browser.favorites.v1", "<5B5D>"]
            app.launch()
            defer { app.terminate() }
            let browserTab = app.buttons[browser].firstMatch
            XCTAssertTrue(browserTab.waitForExistence(timeout: 12), locale)

            #if targetEnvironment(simulator)
            XCTAssertTrue(app.buttons["discover.browser"].waitForExistence(timeout: 8), locale)

            // Exercise the local directory and cast controls without contacting a site or starting a broadcast.
            browserTab.tap()
            XCTAssertTrue(app.textFields["phone.browser.query"].waitForExistence(timeout: 8), locale)

            app.buttons[cast].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["cast.phone.status"].waitForExistence(timeout: 8), locale)
            // Check the rendered SwiftUI label. String-table coverage alone
            // cannot catch an unlocalized Text(String) in a helper view.
            XCTAssertTrue(app.staticTexts[privacyTip].firstMatch.waitForExistence(timeout: 5), locale)

            app.buttons[home].firstMatch.tap()
            XCTAssertTrue(app.buttons["discover.browser"].waitForExistence(timeout: 8), locale)
            let iptv = app.descendants(matching: .any)["phone.iptv"].firstMatch
            for _ in 0..<3 where !iptv.isHittable { app.swipeUp() }
            XCTAssertTrue(iptv.isHittable, locale)
            iptv.tap()
            XCTAssertTrue(app.buttons["iptv.addPlaylist"].waitForExistence(timeout: 8), locale)
            #endif
        }
    }

    @MainActor
    func testBrowserTabAcceptsInputAndRejectsExternalSchemes() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        XCTAssertTrue(app.buttons["discover.browser"].waitForExistence(timeout: 12))
        app.buttons["Tarayıcı"].firstMatch.tap()
        let query = app.textFields["phone.browser.query"]
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        query.tap()
        query.typeText("custom://unsupported")
        app.buttons["phone.browser.go"].tap()
        XCTAssertTrue(app.staticTexts["phone.browser.invalid"].waitForExistence(timeout: 5))
        XCTAssertTrue(query.exists)
        app.buttons["Temizle"].firstMatch.tap()
        XCTAssertTrue(app.buttons["phone.browser.open"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPhoneHomeReachesIPTVAndLinkPlayerWithoutOpeningLegacyTools() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        XCTAssertTrue(app.buttons["discover.browser"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["discover.vehicleTrials"].firstMatch.exists)

        func reveal(_ element: XCUIElement) {
            for _ in 0..<5 where !element.isHittable { app.swipeUp() }
            XCTAssertTrue(element.exists && element.isHittable)
        }
        let iptv = app.descendants(matching: .any)["phone.iptv"].firstMatch
        reveal(iptv)
        iptv.tap()
        let addPlaylist = app.buttons["iptv.addPlaylist"]
        XCTAssertTrue(addPlaylist.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["iptv.importFile"].isHittable)
        let search = app.buttons["iptv.phone.search"]
        let heading = app.descendants(matching: .any)["iptv.phone.channelsHeading"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertTrue(search.isHittable)
        XCTAssertGreaterThan(search.frame.midX, heading.frame.midX)
        XCTAssertEqual(heading.frame.midY, search.frame.midY, accuracy: 6)
        search.tap()
        let field = app.textFields["iptv.phone.searchQuery"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("tv8")
        XCTAssertEqual(field.value as? String, "tv8")
        search.tap()
        XCTAssertFalse(app.textFields["iptv.phone.searchQuery"].exists)
        // iOS 27 can expose the system Back control as Other rather than Button.
        // Exercise the real navigation stack through its standard edge gesture.
        let leftEdge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let rightSide = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        leftEdge.press(forDuration: 0.05, thenDragTo: rightSide)
        let leftIPTV = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: addPlaylist)
        XCTAssertEqual(XCTWaiter.wait(for: [leftIPTV], timeout: 8), .completed)

        let directLink = app.descendants(matching: .any)["phone.playLink"].firstMatch
        XCTAssertTrue(directLink.waitForExistence(timeout: 8))
        reveal(directLink)
        directLink.tap()
        let address = app.textFields["mediaLink.url"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["mediaLink.play"].isEnabled,
                       "An empty direct-media URL must not start playback.")
    }

    @MainActor
    func testCastAndChannelFavoritesAreReachableWithoutStartingScreenCapture() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        XCTAssertTrue(app.buttons["discover.browser"].waitForExistence(timeout: 12))
        let cast = app.buttons["phone.cast"]
        for _ in 0..<5 where !cast.isHittable { app.swipeUp() }
        XCTAssertTrue(cast.waitForExistence(timeout: 8))
        XCTAssertTrue(cast.isHittable)
        cast.tap()
        XCTAssertTrue(app.staticTexts["cast.phone.status"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["cast.phone.start"].exists,
                       "The Cast page must offer the explicit system-sharing action.")
        // Do not activate screen recording from automated navigation tests.
        let favorites = app.buttons["Favoriler"].firstMatch
        XCTAssertTrue(favorites.isHittable)
        favorites.tap()
        let channels = app.descendants(matching: .any)["phone.favoriteChannels"].firstMatch
        XCTAssertTrue(channels.waitForExistence(timeout: 8))
        channels.tap()
        XCTAssertTrue(app.buttons["iptv.addPlaylist"].waitForExistence(timeout: 8))
    }
}
