import UIKit
import WebKit
import XCTest
@testable import CarPlayVideo

final class CarWindowBrowserTests: XCTestCase {
    @MainActor
    private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor
    private func control(_ identifier: String, in controller: CarWindowBrowserController) throws -> UIButton {
        try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == identifier }, identifier)
    }

    @MainActor
    private func tap(_ identifier: String, in controller: CarWindowBrowserController) throws {
        try control(identifier, in: controller).sendActions(for: .touchUpInside)
        controller.view.layoutIfNeeded()
    }

    @MainActor
    func testFirstFrameAndReactivationShowBothModeChoices() throws {
        let controller = CarWindowBrowserController()
        for size in [CGSize(width: 480, height: 240), CGSize(width: 768, height: 480)] {
            controller.view.frame = CGRect(origin: .zero, size: size)
            for attempt in 0...1 {
                controller.view.layoutIfNeeded()
                let parked = try control("carWindow.parked", in: controller)
                let audio = try control("carWindow.notParked", in: controller)
                for button in [parked, audio] {
                    let frame = button.convert(button.bounds, to: controller.view)
                    XCTAssertTrue(controller.view.bounds.contains(frame))
                    XCTAssertGreaterThanOrEqual(frame.height, 44)
                    let hit = try XCTUnwrap(controller.view.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil))
                    XCTAssertTrue(hit === button || hit.isDescendant(of: button))
                }
                XCTAssertFalse(parked.frame.intersects(audio.frame))
                try tap(attempt == 0 ? "carWindow.parked" : "carWindow.notParked", in: controller)
                XCTAssertNotNil(try control("carWindow.iptv", in: controller))
                controller.resetForInactivity()
            }
        }
    }

    @MainActor
    func testCompactToolbarAndPageScalePreserveNavigationControls() throws {
        for size in [CGSize(width: 480, height: 240), CGSize(width: 800, height: 350)] {
            let controller = CarWindowBrowserController()
            controller.loadViewIfNeeded()
            controller.view.frame = CGRect(origin: .zero, size: size)
            defer { controller.resetForInactivity() }
            try tap("carWindow.parked", in: controller)
            try tap("carWindow.address", in: controller)
            for character in "localhost" { try tap("carWindow.key." + String(character), in: controller) }
            try tap("carWindow.keyboard.submit", in: controller)
            let views = descendants(controller.view)
            let web = try XCTUnwrap(views.compactMap { $0 as? WKWebView }.first)
            web.stopLoading()
            XCTAssertEqual(web.pageZoom, 0.5, accuracy: 0.001)
            XCTAssertEqual(web.configuration.defaultWebpagePreferences.preferredContentMode, .desktop)
            let toolbar = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "carWindow.toolbar" })
            XCTAssertEqual(toolbar.bounds.height, 26, accuracy: 0.5)
            let navigation = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "carWindow.navigation" })
            XCTAssertEqual(navigation.bounds.height, 26, accuracy: 0.5)
            XCTAssertGreaterThan(web.bounds.height, size.height - 72)
            XCTAssertFalse(views.contains { $0.accessibilityIdentifier == "carWindow.youtube" },
                           "The removed YouTube-home toolbar control is still present.")
            let address = try control("carWindow.address", in: controller)
            XCTAssertGreaterThan(address.bounds.width, 240)
            for id in ["back", "home", "address", "favorite", "search", "fillVideo", "mode"] {
                let button = try control("carWindow." + id, in: controller)
                XCTAssertTrue(controller.view.bounds.contains(button.convert(button.bounds, to: controller.view)), id)
                XCTAssertGreaterThanOrEqual(button.bounds.height, 26)
            }
            try tap("carWindow.home", in: controller)
            XCTAssertNotNil(try control("carWindow.shortcut.youtube", in: controller))
            XCTAssertFalse(descendants(controller.view).contains { $0 === web })
        }
        // The setting belongs to the car controller, not all browser tabs.
        XCTAssertEqual(BrowserTab().webView.pageZoom, 1)
    }

    @MainActor
    func testYouTubeSearchKeyboardAndQueryKeepSiteContext() throws {
        let query = "müzik + C++ & İstanbul?"
        let target = try XCTUnwrap(CarYouTubeSearchBridge.resultsURL(for: "  " + query + "\n"))
        let parts = try XCTUnwrap(URLComponents(url: target, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.host, "www.youtube.com")
        XCTAssertEqual(parts.path, "/results")
        XCTAssertEqual(parts.queryItems, [URLQueryItem(name: "search_query", value: query)])
        XCTAssertFalse(target.absoluteString.contains("+"), "A literal plus would decode as a space.")
        XCTAssertNil(CarYouTubeSearchBridge.resultsURL(for: " \n"))
        for host in ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"] {
            XCTAssertTrue(CarYouTubeSearchBridge.isYouTubePage(URL(string: "https://" + host + "/")))
        }
        for address in ["https://notyoutube.com/", "https://youtube.com.evil.test/",
                        "https://youtube.com@evil.test/", "file:///youtube.com", "https://www.google.com/"] {
            XCTAssertFalse(CarYouTubeSearchBridge.isYouTubePage(URL(string: address)), address)
        }

        let controller = CarWindowBrowserController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 800, height: 350)
        defer { controller.resetForInactivity() }
        try tap("carWindow.parked", in: controller)
        try tap("carWindow.shortcut.youtube", in: controller)
        descendants(controller.view).compactMap { $0 as? WKWebView }.first?.stopLoading()
        XCTAssertEqual(try control("carWindow.search", in: controller).accessibilityLabel, String(localized: "YouTube’da ara"))
        try tap("carWindow.search", in: controller)
        let youtubeValue = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "carWindow.keyboard.value" })
        XCTAssertEqual(youtubeValue.currentTitle, String(localized: "YouTube’da arayın"))
        try tap("carWindow.keyboard.cancel", in: controller)
        try tap("carWindow.home", in: controller)
        try tap("carWindow.shortcut.google", in: controller)
        let googleValue = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "carWindow.keyboard.value" })
        XCTAssertEqual(googleValue.currentTitle, String(localized: "Google’da arayın"), "The home Google shortcut inherited the previous YouTube search.")
    }

    @MainActor
    func testYouTubeHomeReplacesTabAndPreservesSessionAcrossSearch() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let controller = CarWindowBrowserController()
        controller.view.frame = CGRect(x: 0, y: 0, width: 800, height: 350)
        defer { controller.resetForInactivity() }

        func visibleWeb() -> WKWebView? {
            descendants(controller.view).compactMap { $0 as? WKWebView }.first
        }
        func openShortcut() async throws -> WKWebView {
            try tap("carWindow.shortcut.youtube", in: controller)
            let deadline = ContinuousClock.now.advanced(by: .seconds(6))
            while visibleWeb() == nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
            let web = try XCTUnwrap(visibleWeb())
            web.stopLoading()
            return web
        }

        try tap("carWindow.parked", in: controller)
        let first = try await openShortcut()
        let oldStore = first.configuration.websiteDataStore
        XCTAssertTrue(oldStore.isPersistent)
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "handoff_" + UUID().uuidString, .value: "retained",
            .domain: "carplayvideo-handoff.example", .path: "/", .secure: "TRUE",
            .expires: Date().addingTimeInterval(300)
        ]))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            oldStore.httpCookieStore.setCookie(cookie) { done.resume() }
        }
        defer { oldStore.httpCookieStore.delete(cookie, completionHandler: nil) }

        try tap("carWindow.home", in: controller)
        let next = try await openShortcut()
        XCTAssertFalse(first === next)
        XCTAssertNil(first.superview)
        XCTAssertNil(first.navigationDelegate)
        XCTAssertNil(first.uiDelegate)
        XCTAssertEqual(descendants(controller.view).compactMap { $0 as? WKWebView }.count, 1)
        XCTAssertTrue(next.configuration.websiteDataStore.isPersistent)
        XCTAssertEqual(next.configuration.mediaTypesRequiringUserActionForPlayback, .all)
        XCTAssertEqual(next.pageZoom, 0.5, accuracy: 0.001)

        // Exercise toolbar bindings immediately, without waiting for a remote page.
        try tap("carWindow.search", in: controller)
        XCTAssertEqual(try control("carWindow.keyboard.value", in: controller).currentTitle,
                       String(localized: "YouTube’da arayın"))
        try tap("carWindow.key.q", in: controller)
        try tap("carWindow.keyboard.submit", in: controller)
        XCTAssertNil(descendants(controller.view).first { $0.accessibilityIdentifier == "carWindow.keyboard.submit" })
        XCTAssertTrue(visibleWeb() === next)
        next.stopLoading()
        let cookies = await withCheckedContinuation { (done: CheckedContinuation<[HTTPCookie], Never>) in
            next.configuration.websiteDataStore.httpCookieStore.getAllCookies { done.resume(returning: $0) }
        }
        XCTAssertTrue(cookies.contains { $0.name == cookie.name && $0.value == cookie.value })
        XCTAssertTrue(visibleWeb() === next)
    }

    @MainActor
    func testOnlyExternalYouTubeMainFrameGetLinksCreateFreshTabs() throws {
        let external = try XCTUnwrap(URL(string: "https://video.example/show"))
        let watch = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=sample"))
        func opens(_ from: URL?, _ to: URL, type: WKNavigationType = .linkActivated,
                   method: String? = "GET", mainSource: Bool = true, mainTarget: Bool = true) -> Bool {
            BrowserTab.opensYouTubeLink(from: from, on: from, to: to, type: type, method: method,
                                        mainSource: mainSource, mainTarget: mainTarget)
        }
        for host in ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"] {
            let target = try XCTUnwrap(URL(string: "https://\(host)/sample"))
            XCTAssertTrue(opens(external, target), host)
            XCTAssertFalse(opens(target, watch), host)
        }
        for host in ["accounts.google.com", "consent.google.com"] {
            XCTAssertFalse(opens(try XCTUnwrap(URL(string: "https://\(host)/")), watch), host)
        }
        for address in ["https://youtube.com.example/", "https://notyoutube.com/", "file:///youtube.com"] {
            XCTAssertFalse(opens(external, try XCTUnwrap(URL(string: address))), address)
        }
        for type in [WKNavigationType.backForward, .reload, .formSubmitted, .formResubmitted, .other] {
            XCTAssertFalse(opens(external, watch, type: type))
        }
        XCTAssertFalse(opens(nil, watch))
        XCTAssertFalse(opens(external, watch, method: "POST"))
        XCTAssertFalse(opens(external, watch, method: nil))
        XCTAssertFalse(opens(external, watch, mainSource: false))
        XCTAssertFalse(opens(external, watch, mainTarget: false))
    }

    @MainActor
    func testStaleSourceFrameCannotReplaceCurrentYouTubeTab() throws {
        let external = try XCTUnwrap(URL(string: "https://video.example/watch"))
        let youtube = try XCTUnwrap(URL(string: "https://www.youtube.com/"))
        let target = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=sample"))
        let blank = try XCTUnwrap(URL(string: "about:blank"))
        let signIn = try XCTUnwrap(URL(string: "https://accounts.google.com/"))
        func opens(_ source: URL?, on page: URL?) -> Bool {
            BrowserTab.opensYouTubeLink(from: source, on: page, to: target, type: .linkActivated,
                                        method: "GET", mainSource: true, mainTarget: true)
        }
        XCTAssertFalse(opens(external, on: youtube))
        XCTAssertFalse(opens(external, on: signIn))
        XCTAssertFalse(opens(blank, on: youtube))
        XCTAssertFalse(opens(external, on: nil))
        XCTAssertFalse(opens(blank, on: blank))
        XCTAssertTrue(opens(external, on: external.appendingPathComponent("episode")))
    }

    @MainActor
    func testShellTabsPreserveBrowserAndSavedSiteWhileParkResetClosesEverything() throws {
        let suite = "CarPlayVideo.RootFavoriteTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let isolatedFavorites = BrowserFavorites(defaults: defaults)
        let bareRoot = try XCTUnwrap(URL(string: "https://favorite.test"))
        let slashRoot = try XCTUnwrap(URL(string: "https://favorite.test/"))
        let queryRoot = try XCTUnwrap(URL(string: "https://favorite.test/?channel=1"))
        let fragmentRoot = try XCTUnwrap(URL(string: "https://favorite.test/#player"))
        isolatedFavorites.toggle(title: "Root", url: bareRoot)
        XCTAssertTrue(isolatedFavorites.contains(slashRoot))
        XCTAssertEqual(isolatedFavorites.entries.count, 1)
        XCTAssertFalse(isolatedFavorites.contains(queryRoot))
        XCTAssertFalse(isolatedFavorites.contains(fragmentRoot))
        isolatedFavorites.toggle(title: "Same root", url: slashRoot)
        XCTAssertTrue(isolatedFavorites.entries.isEmpty, "Toggling the slash spelling must remove the same favorite.")
        isolatedFavorites.toggle(title: "Root", url: slashRoot)
        isolatedFavorites.toggle(title: "Query", url: queryRoot)
        isolatedFavorites.toggle(title: "Fragment", url: fragmentRoot)
        XCTAssertEqual(isolatedFavorites.entries.count, 3, "Queries and fragments must remain distinct favorites.")
        let reloadedFavorites = BrowserFavorites(defaults: defaults)
        XCTAssertTrue(reloadedFavorites.contains(bareRoot))
        reloadedFavorites.remove(try XCTUnwrap(reloadedFavorites.entries.first(where: { $0.url == slashRoot })))
        XCTAssertFalse(reloadedFavorites.contains(bareRoot))
        XCTAssertFalse(reloadedFavorites.contains(slashRoot))
        XCTAssertTrue(reloadedFavorites.contains(queryRoot))
        XCTAssertTrue(reloadedFavorites.contains(fragmentRoot))

        let controller = CarWindowBrowserController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 800, height: 350)
        defer { controller.resetForInactivity() }
        try tap("carWindow.parked", in: controller)
        for section in ["home", "favorites", "cast", "browser"] {
            XCTAssertNotNil(try control("carWindow.tab." + section, in: controller))
        }
        try tap("carWindow.address", in: controller)
        for character in "shell.test" { try tap("carWindow.key." + String(character), in: controller) }
        try tap("carWindow.keyboard.submit", in: controller)
        let web = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? WKWebView }.first)
        web.stopLoading()
        let target = try XCTUnwrap(BrowserAddress.resolve("shell.test"))
        let wasFavorite = BrowserFavorites.shared.contains(target)
        if !wasFavorite { try tap("carWindow.favorite", in: controller) }
        defer {
            if !wasFavorite, BrowserFavorites.shared.contains(target) {
                BrowserFavorites.shared.toggle(title: "", url: target)
            }
        }
        XCTAssertTrue(BrowserFavorites.shared.contains(target),
                      "Tapping the favorite control should save the requested page.")
        try tap("carWindow.tab.favorites", in: controller)
        XCTAssertNotNil(try control("carWindow.favoriteChannels", in: controller))
        XCTAssertFalse(descendants(controller.view).contains { $0 === web })
        try tap("carWindow.tab.browser", in: controller)
        XCTAssertTrue(descendants(controller.view).contains { $0 === web }, "Returning to Browser discarded the existing WKWebView.")
        XCTAssertEqual(web.pageZoom, 0.5, accuracy: 0.001)
        try tap("carWindow.tab.cast", in: controller)
        XCTAssertTrue(descendants(controller.view).contains { $0.accessibilityIdentifier == "cast.car.instructions" })
        try tap("carWindow.tab.home", in: controller)
        XCTAssertNotNil(try control("carWindow.iptv", in: controller))
        XCTAssertNotNil(try control("carWindow.playLink", in: controller))
        controller.resetForInactivity()
        XCTAssertNotNil(try control("carWindow.parked", in: controller))
        XCTAssertFalse(descendants(controller.view).contains { $0.accessibilityIdentifier == "carWindow.navigation" })
        XCTAssertFalse(descendants(controller.view).contains { $0 === web })
    }

    @MainActor
    func testDirectLinkUsesExistingKeyboardAndAudioModeDoesNotExposeBrowser() throws {
        let controller = CarWindowBrowserController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 800, height: 350)
        defer { controller.resetForInactivity() }
        try tap("carWindow.notParked", in: controller)
        XCTAssertFalse(descendants(controller.view).contains { $0.accessibilityIdentifier == "carWindow.address" })
        XCTAssertNotNil(try control("carWindow.iptv", in: controller))
        try tap("carWindow.playLink", in: controller)
        XCTAssertNotNil(try control("carWindow.keyboard.submit", in: controller))
        try tap("carWindow.keyboard.cancel", in: controller)
        XCTAssertFalse(descendants(controller.view).contains { $0.accessibilityIdentifier == "carWindow.keyboard.submit" })
        try tap("carWindow.mode", in: controller)
        XCTAssertNotNil(try control("carWindow.parked", in: controller))
    }

    @MainActor
    func testHomeKeepsSearchVisibleAndShortcutsReachableOnSmallCarDisplays() throws {
        func descendants(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        for size in [CGSize(width: 480, height: 240), CGSize(width: 800, height: 350)] {
            var destinations: [URL] = []
            var addressRequests = 0
            let home = CarBrowserHome(open: { destinations.append($0) },
                                      address: { addressRequests += 1 }, mode: {})
            home.frame = CGRect(origin: .zero, size: size)
            home.layoutIfNeeded()
            home.layoutIfNeeded() // Resolve the grid rows created for the available width.
            let views = descendants(home)
            func button(_ id: String) throws -> UIButton {
                try XCTUnwrap(views.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == id }, id)
            }
            let search = try button("carWindow.address")
            let originalSearchFrame = search.convert(search.bounds, to: home)
            XCTAssertFalse(views.contains { $0.accessibilityIdentifier == "carWindow.example" })
            for id in ["carWindow.address", "carWindow.mode"] {
                let control = try button(id)
                let frame = control.convert(control.bounds, to: home)
                XCTAssertTrue(home.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(id) clips at \(size)")
                XCTAssertGreaterThanOrEqual(frame.height, 35.5, "\(id) is too small at \(size)")
            }
            let catalog = try XCTUnwrap(views.compactMap { $0 as? UIScrollView }.first {
                $0.accessibilityIdentifier == "carWindow.home.catalog"
            })
            XCTAssertGreaterThan(catalog.bounds.height, 80)
            XCTAssertLessThanOrEqual(catalog.contentSize.width, catalog.bounds.width + 0.5,
                                     "The catalog requires horizontal scrolling at \(size).")
            let shortcuts = views.compactMap { $0 as? UIButton }.filter {
                $0.accessibilityIdentifier?.hasPrefix("carWindow.shortcut.") == true
            }
            let identifiers = Set(shortcuts.compactMap(\.accessibilityIdentifier))
            let sites = [ShortcutSection.google] + ShortcutSection.directory.flatMap(\.sites)
            XCTAssertEqual(identifiers, Set(sites.map { "carWindow.shortcut." + $0.id }))
            XCTAssertEqual(shortcuts.count, identifiers.count, "Each shortcut must have a unique identifier.")
            for shortcut in shortcuts {
                let frame = shortcut.convert(shortcut.bounds, to: home)
                XCTAssertGreaterThanOrEqual(frame.width, 80, "\(shortcut.accessibilityIdentifier ?? "") at \(size)")
                XCTAssertGreaterThanOrEqual(frame.height, 44)
                XCTAssertGreaterThanOrEqual(frame.minX, -0.5)
                XCTAssertLessThanOrEqual(frame.maxX, home.bounds.maxX + 0.5)
            }
            let google = try button("carWindow.shortcut.google")
            catalog.scrollRectToVisible(google.convert(google.bounds, to: catalog), animated: false)
            home.layoutIfNeeded()
            let visibleGoogle = google.convert(google.bounds, to: home)
                .intersection(catalog.convert(catalog.bounds, to: home))
            XCTAssertGreaterThanOrEqual(visibleGoogle.height, 44, "Google cannot be reached at \(size).")
            XCTAssertEqual(search.convert(search.bounds, to: home), originalSearchFrame,
                           "Scrolling the catalog moved the address control.")
            search.sendActions(for: .touchUpInside)
            XCTAssertEqual(addressRequests, 1)
            google.sendActions(for: .touchUpInside)
            try button("carWindow.shortcut.youtube").sendActions(for: .touchUpInside)
            XCTAssertEqual(destinations.map(\.absoluteString), ["https://www.google.com/", "https://www.youtube.com/"])
        }
    }

    @MainActor
    func testElementFullscreenIsEnabledAcrossParkedWindowNavigations() throws {
        let tab = BrowserTab(isParkedCarTab: true, allowsElementFullscreen: true)
        defer { tab.goHome() }
        for (address, enabled) in [
            ("https://video.example/live", true),
            ("https://www.youtube.com/", true),
            ("https://m.youtube.com/watch?v=sample00000", true),
            ("https://www.youtube-nocookie.com/embed/sample00000", true),
            ("https://youtu.be/sample00000", true),
            ("https://notyoutube.com/", true)
        ] {
            tab.open(try XCTUnwrap(URL(string: address)))
            XCTAssertEqual(tab.webView.configuration.preferences.isElementFullscreenEnabled, enabled, address)
            tab.stop()
        }
        // The phone and older template-based parked browser retain their configuration.
        XCTAssertFalse(BrowserTab().webView.configuration.preferences.isElementFullscreenEnabled)
        XCTAssertFalse(BrowserTab(isParkedCarTab: true).webView.configuration.preferences.isElementFullscreenEnabled)
    }

    @MainActor
    func testPhoneHostedControllerRequiresParkAgainAfterInactivity() throws {
        let phoneScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: phoneScene)
        let controller = CarWindowBrowserController()
        window.rootViewController = controller
        window.isHidden = false
        defer { window.isHidden = true }

        func visible(in view: UIView) -> [UIView] {
            guard !view.isHidden, view.alpha > 0 else { return [] }
            return [view] + view.subviews.flatMap { visible(in: $0) }
        }
        func button(_ id: String) -> UIButton? {
            visible(in: controller.view).compactMap { $0 as? UIButton }
                .first { $0.accessibilityIdentifier == id }
        }
        func tap(_ id: String) throws {
            let control = try XCTUnwrap(button(id), id)
            control.sendActions(for: .touchUpInside)
            controller.view.layoutIfNeeded()
        }

        controller.view.layoutIfNeeded()
        XCTAssertNil(button("carWindow.address"))
        try tap("carWindow.parked")
        try tap("carWindow.address")
        for character in "localhost" { try tap("carWindow.key." + String(character)) }
        try tap("carWindow.keyboard.submit")
        let web = try XCTUnwrap(visible(in: controller.view).compactMap { $0 as? WKWebView }.first)
        XCTAssertTrue(web.configuration.allowsInlineMediaPlayback)
        XCTAssertTrue(web.configuration.preferences.isElementFullscreenEnabled)
        XCTAssertEqual(web.configuration.mediaTypesRequiringUserActionForPlayback, .all)
        try tap("carWindow.address")
        XCTAssertNotNil(button("carWindow.keyboard.submit"))
        controller.resetForInactivity()
        controller.view.layoutIfNeeded()
        XCTAssertNotNil(button("carWindow.parked"))
        XCTAssertNil(button("carWindow.keyboard.submit"))
        XCTAssertNil(button("carWindow.address"))
        XCTAssertFalse(visible(in: controller.view).contains { $0 === web })
    }
}
