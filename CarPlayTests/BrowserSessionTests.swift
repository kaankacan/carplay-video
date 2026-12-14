import WebKit
import XCTest
@testable import CarPlayVideo

final class BrowserSessionTests: XCTestCase {
    @MainActor
    func testBundledFilterCompilesInWebKit() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "BrowserAds", withExtension: "json"))
        let json = try String(contentsOf: url, encoding: .utf8)
        let store = try XCTUnwrap(WKContentRuleListStore.default())
        let done = expectation(description: "Compile local browser rules")
        store.compileContentRuleList(forIdentifier: "CarPlayVideo-resource-tests", encodedContentRuleList: json) { list, error in
            XCTAssertNil(error)
            XCTAssertNotNil(list)
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 8)
    }

    func testAddressesAndSearchesPreserveTheUsersInput() throws {
        XCTAssertEqual(BrowserAddress.resolve("  youtube.com/feed/subscriptions  ")?.absoluteString,
                       "https://youtube.com/feed/subscriptions")
        XCTAssertEqual(BrowserAddress.resolve("example.org:8080/video")?.port, 8080)
        XCTAssertEqual(BrowserAddress.resolve("http://example.org/video")?.scheme, "http")

        let query = "C++ & Türkçe #müzik?"
        let search = try XCTUnwrap(BrowserAddress.resolve(query))
        let parts = try XCTUnwrap(URLComponents(url: search, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.host, "www.google.com")
        XCTAssertEqual(parts.queryItems?.first(where: { $0.name == "q" })?.value, query)
        XCTAssertFalse(try XCTUnwrap(parts.percentEncodedQuery).contains("+"))
        let explicitSearch = try XCTUnwrap(BrowserAddress.googleSearchURL(for: "youtube.com"))
        XCTAssertEqual(URLComponents(url: explicitSearch, resolvingAgainstBaseURL: false)?.queryItems?.first?.value,
                       "youtube.com", "The Google search action must search even when the query looks like an address.")
        XCTAssertNil(BrowserAddress.googleSearchURL(for: "  "))
    }

    func testExternalSchemesAndCredentialBearingAddressesAreRejected() {
        for input in ["", "  ", "javascript:alert(1)", "file:///etc/hosts", "data:text/plain,test",
                      "youtube://video", "custom.app://resource", "https://name:password@example.org"] {
            XCTAssertNil(BrowserAddress.resolve(input), input)
        }
    }

    @MainActor
    func testPhoneTabUsesPersistentDesktopBrowsingAndLocalMediaPlayback() {
        let tab = BrowserTab()
        let config = tab.webView.configuration
        XCTAssertEqual(config.defaultWebpagePreferences.preferredContentMode, .desktop)
        XCTAssertTrue(config.websiteDataStore.isPersistent)
        XCTAssertTrue(config.allowsInlineMediaPlayback)
        XCTAssertFalse(config.allowsAirPlayForMediaPlayback)
        XCTAssertTrue(tab.isHome)
        XCTAssertFalse(tab.canGoBack)
        XCTAssertFalse(tab.canGoForward)
    }

    @MainActor
    func testPhoneAndParkedBrowserSharePersistentCookies() async throws {
        let phone = BrowserTab()
        let parked = BrowserTab(isParkedCarTab: true, allowsElementFullscreen: true)
        let phoneStore = phone.webView.configuration.websiteDataStore.httpCookieStore
        let carStore = parked.webView.configuration.websiteDataStore.httpCookieStore
        let marker = UUID().uuidString
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .name: "carplayvideo_test_session", .value: marker, .domain: "carplayvideo-session.example",
            .path: "/", .secure: "TRUE", .expires: Date().addingTimeInterval(300)
        ]))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            phoneStore.setCookie(cookie) { done.resume() }
        }
        let cookies = await withCheckedContinuation { (done: CheckedContinuation<[HTTPCookie], Never>) in
            carStore.getAllCookies { done.resume(returning: $0) }
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            phoneStore.delete(cookie) { done.resume() }
        }
        XCTAssertTrue(cookies.contains { $0.name == cookie.name && $0.value == marker })
    }

    @MainActor
    func testSwitchingAndClosingTabsAlwaysLeavesAUsableSelection() {
        let session = BrowserSession()
        let first = session.selectedTab
        session.addTab()
        let second = session.selectedTab
        XCTAssertNotEqual(first.id, second.id)
        session.addTab()
        let third = session.selectedTab
        session.select(second)
        session.close(first)
        XCTAssertEqual(session.selectedTab.id, second.id)
        session.close(second)
        XCTAssertEqual(session.selectedTab.id, third.id)
        session.close(third)
        XCTAssertEqual(session.tabs.count, 1)
        XCTAssertEqual(session.selectedTab.id, session.tabs[0].id)
        XCTAssertNotEqual(session.selectedTab.id, third.id)
        XCTAssertTrue(session.selectedTab.isHome)
    }
}
