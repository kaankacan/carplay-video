import Combine
import SwiftUI
import WebKit

enum BrowserAddress {
    static func resolve(_ input: String, allowSearch: Bool = true) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let explicit = URLComponents(string: text)
        if let scheme = explicit?.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            guard let url = explicit?.url, isWebURL(url) else { return nil }
            return url
        }
        if explicit?.scheme != nil, text.contains("://") { return nil }
        if text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
           let candidate = URL(string: "https://" + text), isWebURL(candidate),
           let host = candidate.host,
           host.contains(".") || host == "localhost" || host.contains(":") {
            return candidate
        }
        guard allowSearch, explicit?.scheme == nil else { return nil }

        return googleSearchURL(for: text)
    }

    static func googleSearchURL(for input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var search = URLComponents(string: "https://www.google.com/search")
        search?.queryItems = [URLQueryItem(name: "q", value: text)]
        // Query form decoders interpret an unescaped plus as a space.
        if let query = search?.percentEncodedQuery {
            search?.percentEncodedQuery = query.replacingOccurrences(of: "+", with: "%2B")
        }
        return search?.url
    }

    static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return false }
        return true
    }
}

@MainActor
final class BrowserSession: ObservableObject {
    @Published private(set) var tabs: [BrowserTab]
    @Published private(set) var selectedTab: BrowserTab
    private var active = true
    private weak var tabBeforeParkedSite: BrowserTab?

    init() {
        let home = BrowserTab()
        tabs = [home]
        selectedTab = home
    }

    func addTab() {
        let tab = BrowserTab()
        tabs.append(tab)
        select(tab)
    }

    func openParkedSite(_ url: URL) {
        guard BrowserAddress.isWebURL(url) else { return }
        if !selectedTab.isParkedCarTab { tabBeforeParkedSite = selectedTab }
        let tab: BrowserTab
        if let existing = tabs.first(where: { $0.isParkedCarTab }) {
            tab = existing
        } else {
            tab = BrowserTab(isParkedCarTab: true)
            tabs.append(tab)
        }
        select(tab)
        tab.open(url)
    }

    func closeParkedTab() {
        if let tab = tabs.first(where: { $0.isParkedCarTab }) { close(tab) }
    }

    func selectOrdinaryTab() {
        guard selectedTab.isParkedCarTab else { return }
        if let tab = tabs.last(where: { !$0.isParkedCarTab }) { select(tab) }
        else { addTab() }
    }

    func select(_ tab: BrowserTab) {
        guard selectedTab !== tab, tabs.contains(where: { $0 === tab }) else { return }
        selectedTab.setActive(false)
        selectedTab = tab
        tab.setActive(active)
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.setActive(false)
        tab.webView.stopLoading()
        if tab.isParkedCarTab {
            tab.webView.closeAllMediaPresentations(completionHandler: nil)
            tab.webView.navigationDelegate = nil
            tab.webView.loadHTMLString("", baseURL: nil)
            if selectedTab === tab, let previous = tabBeforeParkedSite { select(previous) }
            tabBeforeParkedSite = nil
        }
        tabs.remove(at: index)
        if tabs.isEmpty { tabs.append(BrowserTab()) }
        if selectedTab === tab {
            selectedTab = tabs[min(index, tabs.count - 1)]
            selectedTab.setActive(active)
        }
    }

    func setActive(_ active: Bool) {
        self.active = active
        selectedTab.setActive(active)
    }

    func pauseAll() {
        for tab in tabs {
            tab.webView.pauseAllMediaPlayback(completionHandler: nil)
        }
    }
}

@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable, WKNavigationDelegate, WKUIDelegate {
    let id = UUID()
    let isParkedCarTab: Bool
    private let allowsWindowElementFullscreen: Bool
    @Published private(set) var isHome = true
    @Published private(set) var errorMessage: String?
    private(set) var webView: WKWebView
    private var observations: [NSKeyValueObservation] = []
    private var requestedURL: URL?
    private var active = true
    private var mediaPlaybackSuspended = false
    private var lastWebRecovery: TimeInterval?
    var onWebProcessLoss: (() -> Void)?
    // Only the parked car controller opts in. Ordinary phone tabs keep their history.
    var onExternalYouTubeLink: ((URL) -> Void)?

    init(isParkedCarTab: Bool = false, allowsElementFullscreen: Bool = false) {
        let windowFullscreen = isParkedCarTab && allowsElementFullscreen
        self.isParkedCarTab = isParkedCarTab
        self.allowsWindowElementFullscreen = windowFullscreen
        webView = Self.makeWebView(parked: isParkedCarTab, desktop: windowFullscreen)
        super.init()
        connectWebView()
    }

    private static func makeWebView(parked: Bool, desktop: Bool) -> WKWebView {
        let config = WKWebViewConfiguration()
        BrowserAdFilter.shared.attach(to: config.userContentController)
        config.defaultWebpagePreferences.preferredContentMode = parked && !desktop ? .mobile : .desktop
        config.preferences.isElementFullscreenEnabled = desktop
        if desktop {
            let viewport = WKUserScript(source: """
                if (location.protocol === 'https:' || location.protocol === 'http:') {
                    let meta = document.querySelector('meta[name="viewport"]');
                    if (!meta) {
                        meta = document.createElement('meta');
                        meta.name = 'viewport';
                        document.head.appendChild(meta);
                    }
                    meta.content = 'width=1100';
                }
                """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
            config.userContentController.addUserScript(viewport)
        }
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = parked
        if parked { config.mediaTypesRequiringUserActionForPlayback = .all }
        config.allowsPictureInPictureMediaPlayback = false
        config.websiteDataStore = .default()
#if DEBUG
        if parked { BrowserPlaybackObservation.install(in: config) }
#endif
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.scrollView.contentInsetAdjustmentBehavior = .never
        return view
    }

    private func observe<Value>(_ keyPath: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
        webView.observe(keyPath, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.objectWillChange.send() }
        }
    }

    private func connectWebView() {
        // Each newly created WKWebView starts with its own unsuspended playback state.
        mediaPlaybackSuspended = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observations = [observe(\.url), observe(\.title), observe(\.estimatedProgress),
                        observe(\.isLoading), observe(\.canGoBack), observe(\.canGoForward),
                        observe(\.fullscreenState)]
    }

    var url: URL? { isHome ? nil : (errorMessage == nil ? webView.url ?? requestedURL : requestedURL) }
    var displayHost: String {
        let host = url?.host?.lowercased() ?? ""
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    var title: String {
        if isHome { return String(localized: "Tarayıcı") }
        if displayHost == "youtube.com" || displayHost.hasSuffix(".youtube.com") { return "YouTube" }
        if errorMessage == nil, let title = webView.title, !title.isEmpty { return title }
        return displayHost
    }
    var canGoBack: Bool { !isHome }
    var canGoForward: Bool { isHome ? requestedURL != nil : webView.canGoForward }
    var isLoading: Bool { !isHome && webView.isLoading }
    var progress: Double { webView.estimatedProgress }

    @discardableResult
    func submit(_ input: String) -> Bool {
        guard let url = BrowserAddress.resolve(input) else { return false }
        open(url)
        return true
    }

    func open(_ url: URL) {
        guard BrowserAddress.isWebURL(url) else { return }
        if isHome, requestedURL != nil {
            // Navigating somewhere new from the start page discards its forward history.
            observations.removeAll()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.stopLoading()
            webView = Self.makeWebView(parked: isParkedCarTab, desktop: allowsWindowElementFullscreen)
            connectWebView()
        }
        isHome = false
        errorMessage = nil
        requestedURL = url
        setActive(active)
#if DEBUG
        if isParkedCarTab, BrowserVideoFixture.loadIfRequested(url, in: webView) {
            // The playback UI test follows two background notifications with one foreground notification.
            if active && !BrowserVideoFixture.audibleEntryEnabled {
                setActive(false)
                setActive(false)
                setActive(true)
            }
            return
        }
#endif
        webView.load(VehicleTrialYouTube.request(for: url))
    }

    func goBack() {
        guard !isHome else { return }
        if errorMessage != nil, let visible = webView.backForwardList.currentItem?.url,
           visible != requestedURL {
            errorMessage = nil
            requestedURL = visible
        } else if webView.canGoBack {
            errorMessage = nil
            webView.goBack()
        } else {
            goHome()
        }
    }

    func goForward() {
        if isHome, requestedURL != nil {
            isHome = false
            setActive(active)
            if webView.backForwardList.currentItem == nil { reload() }
        } else if webView.canGoForward {
            errorMessage = nil
            webView.goForward()
        }
    }

    func goHome() {
        webView.stopLoading()
        isHome = true
        errorMessage = nil
        setActive(active)
    }

    func stop() { webView.stopLoading() }

    func reload() {
        guard !isHome else { return }
        let retry = requestedURL
        let failed = errorMessage != nil
        errorMessage = nil
        if let retry, failed || webView.backForwardList.currentItem == nil {
            webView.load(VehicleTrialYouTube.request(for: retry))
        } else {
            webView.reload()
        }
    }

    func setActive(_ active: Bool) {
        self.active = active
        let suspend = !active || isHome
        // WebKit counts suspensions. A duplicate suspend would need an extra resume.
        guard suspend != mediaPlaybackSuspended else { return }
        mediaPlaybackSuspended = suspend
        if suspend { webView.pauseAllMediaPlayback(completionHandler: nil) }
        webView.setAllMediaPlaybackSuspended(suspend, completionHandler: nil)
    }

    // A user following a main-page link can start a new car browser. Never
    // reinterpret a form, embedded player, redirect or sign-in as a fresh GET.
    static func opensYouTubeLink(from source: URL?, on page: URL?, to target: URL, type: WKNavigationType,
                                 method: String?, mainSource: Bool, mainTarget: Bool) -> Bool {
        guard mainSource, mainTarget, type == .linkActivated, method == "GET",
              let source, let page, CarYouTubeSearchBridge.isYouTubePage(target) else { return false }
#if DEBUG
        if BrowserVideoFixture.audibleEntryEnabled, page.isFileURL, source.isFileURL {
            return page.standardizedFileURL == source.standardizedFileURL
        }
#endif
        // A main frame's request may still describe the previous document.
        // Never replace a visible YouTube tab or interrupt its sign-in flow.
        guard BrowserAddress.isWebURL(page), BrowserAddress.isWebURL(source),
              let host = page.host?.lowercased(), host == source.host?.lowercased(),
              !CarYouTubeSearchBridge.isYouTubePage(page) else { return false }
        return host != "accounts.google.com" && host != "consent.google.com"
    }

    func retire() {
        onWebProcessLoss = nil
        onExternalYouTubeLink = nil
        observations.removeAll()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
        setActive(false)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
#if DEBUG
        if isParkedCarTab, BrowserVideoFixture.isFixtureNavigation(url, requested: requestedURL) {
            decisionHandler(.allow)
            return
        }
#endif
        if action.targetFrame?.isMainFrame == false {
            let scheme = url.scheme?.lowercased() ?? ""
            decisionHandler(BrowserAddress.isWebURL(url) || ["about", "blob", "data"].contains(scheme) ? .allow : .cancel)
            return
        }
        guard BrowserAddress.isWebURL(url) else { decisionHandler(.cancel); return }
        if onExternalYouTubeLink != nil, self.webView === webView, active, !isHome, let page = webView.url,
           Self.opensYouTubeLink(from: action.sourceFrame.request.url ?? page, on: page, to: url,
                                  type: action.navigationType, method: action.request.httpMethod,
                                  mainSource: action.sourceFrame.isMainFrame,
                                  mainTarget: action.targetFrame?.isMainFrame ?? true) {
            decisionHandler(.cancel)
            // Finish the delegate call before detaching this web view.
            Task { @MainActor [weak self, weak webView] in
                guard let self, let webView, self.webView === webView, self.active,
                      !self.isHome, webView.url == page else { return }
                self.onExternalYouTubeLink?(url)
            }
            return
        }
#if DEBUG
        if isParkedCarTab, BrowserVideoFixture.audibleEntryEnabled {
            decisionHandler(.cancel)
            return
        }
#endif
        if action.targetFrame == nil ||
            (action.navigationType == .linkActivated && url.host?.lowercased() != webView.url?.host?.lowercased()) {
            // Keep links and user-initiated popups inside the phone browser.
            decisionHandler(.cancel)
            requestedURL = url
            webView.load(action.request)
            return
        }
        requestedURL = url
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        errorMessage = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        requestedURL = webView.url ?? requestedURL
        errorMessage = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) { report(error) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                 withError error: Error) { report(error) }

    private func report(_ error: Error) {
        let value = error as NSError
        guard !isHome, !(value.domain == NSURLErrorDomain && value.code == NSURLErrorCancelled),
              !(value.domain == WKError.errorDomain && value.code == 102) else { return }
        if let failed = value.userInfo[NSURLErrorFailingURLErrorKey] as? URL, BrowserAddress.isWebURL(failed) {
            requestedURL = failed
        }
        errorMessage = value.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard self.webView === webView, !isHome else { return }
        // A YouTube SPA can change location without a new WKNavigation.
        if let current = webView.url, BrowserAddress.isWebURL(current) { requestedURL = current }
        PlaybackDiagnostics.record(.webLoss)
        onWebProcessLoss?()
        errorMessage = String(localized: "Sayfa kapandı. Yeniden yükleyebilirsin.")
        let now = ProcessInfo.processInfo.systemUptime
        guard isParkedCarTab, active, webView.window?.windowScene?.activationState == .foregroundActive,
              let url = requestedURL, CarYouTubeSearchBridge.isYouTubePage(url),
              lastWebRecovery.map({ now - $0 >= 60 }) ?? true else { return }
        lastWebRecovery = now
        PlaybackDiagnostics.record(.webRetry)
        // Never replay a POST or silently resume playback. A second loss keeps the retry button.
        reload()
    }
}

struct BrowserWebView: UIViewRepresentable {
    let tab: BrowserTab
    func makeUIView(context: Context) -> WKWebView { tab.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
