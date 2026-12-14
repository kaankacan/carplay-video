#if DEBUG
import Foundation
import WebKit

@MainActor
enum BrowserVideoFixture {
    private static let testAddress = URL(string: "https://carplayvideo-test.invalid/video")!
    private static let windowAddress = URL(string: "https://car.test")!
    private static let fullscreenAddress = URL(string: "https://full.test")!
    // In fixture-enabled DEBUG runs this loads our own HTML, not a YouTube page.
    // Its host also exercises the production YouTube fullscreen preference.
    private static let nativeFullscreenAddress = URL(string: "https://youtu.be/full")!
    private static let stretchAddress = URL(string: "https://fit.test")!
    private static let frameAddress = URL(string: "https://frame.test")!
    private static let searchAddress = URL(string: "https://search.test")!
    private static let youtubeControlsAddress = URL(string: "https://yt.test")!
    private static let entrySource = URL(string: "https://vimeo.com/")!
    private static let entryTarget = URL(string: "https://www.youtube.com/")!

    static var audibleEntryEnabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-test-window-browser") && arguments.contains("-test-bundled-web-video")
            && arguments.contains("-test-audible-youtube-entry")
    }

    private static func entryPage(_ url: URL) -> URL? {
        if url == entrySource { return windowPage("handoff-source") }
        if url == entryTarget { return windowPage("handoff-target") }
        return nil
    }

    private static var fixturePage: URL? {
        guard ProcessInfo.processInfo.arguments.contains("-test-bundled-web-video") else { return nil }
        return Bundle.main.url(forResource: "player", withExtension: "html", subdirectory: "ParkedVideoFixture")
    }

    private static var linkPage: URL? {
        guard ProcessInfo.processInfo.arguments.contains("-test-window-browser"),
              ProcessInfo.processInfo.arguments.contains("-test-bundled-web-video") else { return nil }
        return Bundle.main.url(forResource: "window-links", withExtension: "html", subdirectory: "ParkedVideoFixture")
    }

    private static var fullscreenPage: URL? {
        guard ProcessInfo.processInfo.arguments.contains("-test-window-browser"),
              ProcessInfo.processInfo.arguments.contains("-test-bundled-web-video") else { return nil }
        return Bundle.main.url(forResource: "fullscreen", withExtension: "html", subdirectory: "ParkedVideoFixture")
    }

    private static var stretchPage: URL? {
        guard ProcessInfo.processInfo.arguments.contains("-test-window-browser"),
              ProcessInfo.processInfo.arguments.contains("-test-bundled-web-video") else { return nil }
        return Bundle.main.url(forResource: "stretch", withExtension: "html", subdirectory: "ParkedVideoFixture")
    }

    private static var framePage: URL? {
        guard ProcessInfo.processInfo.arguments.contains("-test-window-browser"),
              ProcessInfo.processInfo.arguments.contains("-test-bundled-web-video") else { return nil }
        return Bundle.main.url(forResource: "stretch-frame", withExtension: "html", subdirectory: "ParkedVideoFixture")
    }

    private static func windowPage(_ name: String) -> URL? {
        guard ProcessInfo.processInfo.arguments.contains("-test-window-browser"),
              ProcessInfo.processInfo.arguments.contains("-test-bundled-web-video") else { return nil }
        return Bundle.main.url(forResource: name, withExtension: "html", subdirectory: "ParkedVideoFixture")
    }

    static func loadIfRequested(_ url: URL, in webView: WKWebView) -> Bool {
        if audibleEntryEnabled {
            // In this test a missing resource or unexpected URL must never hit the network.
            if let page = entryPage(url), let resources = Bundle.main.resourceURL {
                webView.loadFileURL(page, allowingReadAccessTo: resources)
            }
            return true
        }
        let page: URL?
        if url == testAddress { page = fixturePage }
        else if url == windowAddress { page = linkPage }
        else if url == fullscreenAddress || url == nativeFullscreenAddress { page = fullscreenPage }
        else if url == stretchAddress { page = stretchPage }
        else if url == frameAddress { page = framePage }
        else if url == searchAddress { page = windowPage("car-search") }
        else if url == youtubeControlsAddress { page = windowPage("youtube-controls") }
        else { return false }
        guard let page, let resources = Bundle.main.resourceURL else { return false }
        // The DEBUG page and shipping trial reference the same bundled silent clip.
        webView.loadFileURL(page, allowingReadAccessTo: resources)
        return true
    }

    static func isFixtureNavigation(_ url: URL, requested: URL?) -> Bool {
        if audibleEntryEnabled {
            guard url.isFileURL, let requested, let page = entryPage(requested) else { return false }
            return url.standardizedFileURL == page.standardizedFileURL
        }
        guard url.isFileURL, let page = fixturePage else { return false }
        let target = url.standardizedFileURL
        if requested == testAddress { return target == page.standardizedFileURL }
        if requested == fullscreenAddress || requested == nativeFullscreenAddress {
            return target == fullscreenPage?.standardizedFileURL
        }
        if requested == stretchAddress { return target == stretchPage?.standardizedFileURL }
        if requested == searchAddress { return target == windowPage("car-search")?.standardizedFileURL }
        if requested == youtubeControlsAddress { return target == windowPage("youtube-controls")?.standardizedFileURL }
        // The child iframe loads while its parent may still be finishing its first navigation.
        if requested == frameAddress {
            return target == framePage?.standardizedFileURL || target == stretchPage?.standardizedFileURL
        }
        guard let index = linkPage?.standardizedFileURL, let requested else { return false }
        if requested == windowAddress { return target == index }
        let files = [index, page.standardizedFileURL, fullscreenPage?.standardizedFileURL,
                     stretchPage?.standardizedFileURL, framePage?.standardizedFileURL].compactMap { $0 }
        return requested.isFileURL && files.contains(requested.standardizedFileURL) && files.contains(target)
    }
}
#endif
