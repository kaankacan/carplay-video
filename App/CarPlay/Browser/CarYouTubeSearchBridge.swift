import WebKit

/// Opens the same car keyboard for a YouTube search control. The native toolbar
/// remains available if YouTube changes its DOM or a particular control is absent.
@MainActor
final class CarYouTubeSearchBridge: NSObject, WKScriptMessageHandler {
    private static let name = "carPlayVideoYouTubeSearch"
    private weak var web: WKWebView?
    private let search: () -> Void
    private var attached = true

    static func isYouTubePage(_ url: URL?) -> Bool {
        guard let url, BrowserAddress.isWebURL(url), let host = url.host?.lowercased() else { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be"
    }

    static func resultsURL(for input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var target = URLComponents(string: "https://www.youtube.com/results")
        target?.queryItems = [URLQueryItem(name: "search_query", value: text)]
        let encodedQuery = target?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        target?.percentEncodedQuery = encodedQuery
        return target?.url
    }

    private static var fixturePage: URL? {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-test-window-browser"),
              ProcessInfo.processInfo.arguments.contains("-test-bundled-web-video") else { return nil }
        return Bundle.main.url(forResource: "car-search", withExtension: "html", subdirectory: "ParkedVideoFixture")
#else
        return nil
#endif
    }

    private static func permitsSearch(from url: URL?) -> Bool {
        if isYouTubePage(url) { return true }
        guard let url, url.isFileURL, let fixturePage else { return false }
        return url.standardizedFileURL == fixturePage.standardizedFileURL
    }

    init(web: WKWebView, search: @escaping () -> Void) {
        self.web = web
        self.search = search
        super.init()
        let content = web.configuration.userContentController
        content.add(self, contentWorld: .defaultClient, name: Self.name)
        content.addUserScript(WKUserScript(source: Self.source, injectionTime: .atDocumentStart,
                                           forMainFrameOnly: true, in: .defaultClient))
    }

    func observeCurrentDocument() {
        guard attached else { return }
        web?.evaluateJavaScript(Self.source, in: nil, in: .defaultClient, completionHandler: nil)
    }

    func detach() {
        guard attached else { return }
        attached = false
        web?.configuration.userContentController.removeScriptMessageHandler(forName: Self.name, contentWorld: .defaultClient)
        web?.evaluateJavaScript("globalThis.carPlayVideoYouTubeSearchBridge?.dispose()", in: nil,
                                in: .defaultClient, completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard attached, message.name == Self.name, message.frameInfo.isMainFrame,
              message.webView === web, Self.permitsSearch(from: web?.url),
              Self.permitsSearch(from: message.frameInfo.request.url),
              let body = message.body as? String, body == "search" else { return }
        search()
    }

    private static var source: String {
        let fixture = [fixturePage?.absoluteString ?? ""]
        let data = (try? JSONSerialization.data(withJSONObject: fixture)) ?? Data("[\"\"]".utf8)
        return template.replacingOccurrences(of: "__CARPLAYVIDEO_TEST_PAGE__", with: String(decoding: data, as: UTF8.self) + "[0]")
    }

    private static let template = #"""
    (() => {
      if (window !== window.top || globalThis.carPlayVideoYouTubeSearchBridge) return;
      const host = location.hostname.toLowerCase();
      const testPage = __CARPLAYVIDEO_TEST_PAGE__;
      if (host !== 'youtube.com' && !host.endsWith('.youtube.com') && (!testPage || location.href !== testPage)) return;
      const headerSelector = 'ytm-mobile-topbar-renderer,header.mobile-topbar-header,ytd-masthead';
      const boxSelector = 'ytm-searchbox,ytm-searchbox-renderer,ytd-searchbox,yt-searchbox,yt-searchbox-desktop';
      const labels = new Set(['search', 'search youtube', 'ara', 'youtube’da ara', "youtube'da ara"]);
      function clicked(event) {
        if (!event.isTrusted) return;
        const path = event.composedPath();
        const element = path.find(node => node instanceof Element);
        if (!element) return;
        const control = element.closest('button,[role="button"],input,a');
        if (!control) return;
        const box = control.closest(boxSelector);
        const header = control.closest(headerSelector);
        // Limit takeover to a search box or the masthead's search button.
        // Do not capture video overlays, voice search, or arbitrary page buttons.
        const label = (control.getAttribute('aria-label') || control.getAttribute('title') || '').trim().toLowerCase();
        const searchInput = control.matches('input[type="search"],input[name="search_query"],input#search') && !!box;
        const searchButton = (box || header) &&
          (labels.has(label) || control.matches('#search-icon-legacy,#search-button,.search-button,button.searchbox-search-button'));
        if (!searchInput && !searchButton) return;
        const handler = window.webkit?.messageHandlers?.carPlayVideoYouTubeSearch;
        if (!handler) return;
        event.preventDefault();
        event.stopImmediatePropagation();
        if (control instanceof HTMLInputElement) control.blur();
        handler.postMessage('search');
      }
      document.addEventListener('click', clicked, true);
      globalThis.carPlayVideoYouTubeSearchBridge = {dispose() {
        document.removeEventListener('click', clicked, true);
        delete globalThis.carPlayVideoYouTubeSearchBridge;
      }};
    })();
    """#
}
