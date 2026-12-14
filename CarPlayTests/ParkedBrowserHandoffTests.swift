import CarPlay
import UIKit
import WebKit
import XCTest
@testable import CarPlayVideo

final class ParkedBrowserHandoffTests: XCTestCase {
    @available(iOS 27.0, *)
    @MainActor
    func testCarSiteShortcutsNeverOpenThePhoneBrowser() throws {
        let bridge = ParkedBrowserHandoff()
        let phone = BrowserSession()
        let ordinary = phone.selectedTab
        var mode = CarSessionMode.parked
        let car = CarBrowser(mode: { mode }, supportsVideo: { true }, handoff: bridge)
        car.updatePhoneHandoffMode(mode)
        defer { car.disconnect() }
        let url = try XCTUnwrap(URL(string: "https://example.org/watch?episode=2"))
        let favorites = [BrowserBookmark(id: UUID(), title: "Kaydedilen site", url: url)]
        let rows = car.makeBrowserTemplate(favorites: favorites).sections.flatMap {
            $0.items.compactMap { $0 as? CPListItem }
        }
        let home = try XCTUnwrap(rows.first { $0.text == "YouTube" })
        let openHome = try XCTUnwrap(home.handler)
        var completions = 0
        openHome(home) { completions += 1 }
        XCTAssertNil(bridge.pending)
        XCTAssertFalse(bridge.presentPending(in: phone))
        XCTAssertEqual(phone.tabs.count, 1)
        XCTAssertTrue(phone.selectedTab === ordinary)

        let site = try XCTUnwrap(rows.first { $0.text == "Kaydedilen site" })
        let select = try XCTUnwrap(site.handler)
        select(site) { completions += 1 }
        XCTAssertNil(bridge.pending)
        XCTAssertFalse(bridge.presentPending(in: phone))
        XCTAssertTrue(phone.selectedTab === ordinary)
        mode = .audioOnly
        car.updatePhoneHandoffMode(mode)
        XCTAssertEqual(phone.tabs.count, 1)
        XCTAssertTrue(phone.selectedTab === ordinary)
        select(site) { completions += 1 }
        XCTAssertEqual(completions, 3)
        XCTAssertNil(bridge.pending)
        XCTAssertFalse(bridge.presentPending(in: phone))
        XCTAssertFalse(bridge.openFromPhone(in: phone))
    }

    @MainActor
    func testExplicitPhoneActionReusesItsAirPlayTabUntilAudioOnlySelection() throws {
        let bridge = ParkedBrowserHandoff()
        let phone = BrowserSession()
        let ordinary = phone.selectedTab
        let owner = UUID()
        bridge.updateCar(owner, mode: .parked)
        defer { bridge.disconnectCar(owner) }
        XCTAssertTrue(bridge.openFromPhone(in: phone))
        let parked = phone.selectedTab
        XCTAssertTrue(parked.isParkedCarTab)
        XCTAssertEqual(parked.url, CarBrowser.youTubeHomeURL)
        XCTAssertTrue(parked.webView.configuration.allowsAirPlayForMediaPlayback)
        XCTAssertTrue(parked.webView.configuration.allowsInlineMediaPlayback)
        XCTAssertFalse(ordinary.webView.configuration.allowsAirPlayForMediaPlayback)
        let url = try XCTUnwrap(URL(string: "https://example.org/watch?episode=2"))
        XCTAssertTrue(bridge.openFromPhone(url, in: phone))
        XCTAssertTrue(phone.selectedTab === parked)
        XCTAssertEqual(parked.url, url)
        XCTAssertEqual(phone.tabs.count, 2)
        bridge.updateCar(owner, mode: .audioOnly)
        XCTAssertTrue(phone.selectedTab === ordinary)
        XCTAssertEqual(phone.tabs.count, 1)
        XCTAssertFalse(bridge.openFromPhone(url, in: phone))
    }

    @MainActor
    func testNewCarSessionRevokesItsPredecessorsPendingRequest() throws {
        let handoff = ParkedBrowserHandoff()
        let old = UUID()
        let new = UUID()
        let first = try XCTUnwrap(URL(string: "https://example.org/one"))
        let second = try XCTUnwrap(URL(string: "https://example.org/two"))
        handoff.updateCar(old, mode: .parked)
        XCTAssertTrue(handoff.request(first, from: old))
        handoff.updateCar(new, mode: .undecided)
        XCTAssertNil(handoff.pending)
        XCTAssertFalse(handoff.request(first, from: old))
        handoff.updateCar(new, mode: .parked)
        XCTAssertTrue(handoff.request(second, from: new))
        handoff.disconnectCar(old)
        XCTAssertEqual(handoff.pending?.url, second)
        handoff.disconnectCar(new)
        XCTAssertNil(handoff.pending)
    }
}

final class YouTubeWatchPageTests: XCTestCase {
    @MainActor
    func testLiveYouTubeWatchPageLoadsInParkedBrowser() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CARPLAYVIDEO_LIVE_YOUTUBE_WEB_TEST"] == "1")
        let handoff = ParkedBrowserHandoff()
        let phone = BrowserSession()
        let owner = UUID()
        handoff.updateCar(owner, mode: .parked)
        defer { handoff.disconnectCar(owner) }
        let url = try XCTUnwrap(URL(string: "https://m.youtube.com/watch?v=jNQXAC9IVRw"))
        XCTAssertTrue(handoff.openFromPhone(url, in: phone))
        let web = phone.selectedTab.webView
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow })
        web.frame = window.bounds
        window.addSubview(web)
        defer { web.removeFromSuperview() }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(35))
        while clock.now < deadline {
            if let actual = web.url, let host = actual.host, ["m.youtube.com", "www.youtube.com", "youtube.com"].contains(host),
               actual.path == "/watch", URLComponents(url: actual, resolvingAgainstBaseURL: false)?
                    .queryItems?.contains(URLQueryItem(name: "v", value: "jNQXAC9IVRw")) == true,
               web.title?.localizedCaseInsensitiveContains("Me at the zoo") == true {
                await attachMediaObservation(from: web)
                return
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        await attachMediaObservation(from: web)
        XCTFail("The public watch document did not report the expected video title in the parked WebKit tab.")
    }

    @MainActor
    private func attachMediaObservation(from web: WKWebView) async {
        let snapshot = """
        (() => {
          const video = document.querySelector('video');
          if (!video) return JSON.stringify({ videoElement: false });
          return JSON.stringify({
            videoElement: true, readyState: video.readyState, paused: video.paused,
            currentTime: video.currentTime, errorCode: video.error?.code ?? 0,
            externalPickerAPI: typeof video.webkitShowPlaybackTargetPicker === 'function',
            selectedWirelessTarget: video.webkitCurrentPlaybackTargetIsWireless === true
          });
        })()
        """
        let result = try? await web.evaluateJavaScript(snapshot)
        let attachment = XCTAttachment(string: result as? String ?? "Media state unavailable")
        attachment.name = "YouTube watch page media state (observation only)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
