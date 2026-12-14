import SafariServices
import SwiftUI
import WebKit

struct YouTubePlaybackView: View {
    let videoID: String?
    let position: Double
    let height: CGFloat
    let save: (Double) -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSite = false
    @State private var status: Status = .checking
    @State private var error: String?
    @State private var attempt = 0
    @State private var savedPosition: Double?
    @MainActor private static var acceptedPolicyThisSession = false

    private enum Status: Equatable {
        case checking, website, embedded, consent
        case unavailable(String)
    }

    private var validID: String? {
        guard let videoID, videoID.utf8.count == 11,
              videoID.utf8.allSatisfy({ byte in
                  (65...90).contains(byte) || (97...122).contains(byte) ||
                  (48...57).contains(byte) || byte == 45 || byte == 95
              }) else { return nil }
        return videoID
    }

    private var watchURL: URL? {
        guard let id = validID else { return nil }
        let time = savedPosition ?? position
        let timestamp = time.isFinite && time >= 1 ? "&t=\(Int(min(time, Double(Int32.max))))s" : ""
        return URL(string: "https://www.youtube.com/watch?v=" + id + timestamp)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if status == .embedded, let id = validID {
                YouTubeFrame(videoID: id, position: savedPosition ?? position,
                             paused: scenePhase == .background || showingSite, save: { time in
                    savedPosition = time
                    save(time)
                }, reportError: { error = $0 })
                .id(attempt)
                .frame(height: height)
                .background(.black)
            }
            VStack(alignment: .leading, spacing: 12) {
                switch status {
                case .checking:
                    ProgressView("Video kontrol ediliyor…")
                case .website:
                    Label("YouTube", systemImage: "play.rectangle.fill").font(.title2.bold())
                    Text("Videoyu YouTube’un web oynatıcısında açabilirsin.").foregroundStyle(.secondary)
                case .consent:
                    Text("YouTube oynatıcısını kullan").font(.headline)
                    Text("Bu özellik YouTube API Hizmetleri’ni kullanır. CarPlayVideo video ve uygulama kimliğini Google’a gönderir. Google, oynatıcıyı sunduğunda çerez kullanabilir, cihaz ve oynatma bilgilerini işleyebilir. İzleme konumunu CarPlayVideo iPhone’unda saklar. Kaydı silmek için videoyu listenden kaldırabilirsin.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("Devam ederek bu gizlilik açıklamasını ve YouTube Hizmet Şartları’nı kabul edersin.")
                        .font(.footnote)
                    Button("Kabul et ve oynatıcıyı aç") {
                        Self.acceptedPolicyThisSession = true
                        status = .checking
                        attempt += 1
                    }
                case .unavailable(let message):
                    Text(message)
                case .embedded:
                    if let error { Text(error) }
                }
                if let watchURL {
                    Button {
                        showingSite = true
                    } label: {
                        Label("YouTube’da izle", systemImage: "play.rectangle")
                    }
                    .buttonStyle(.borderedProminent)
                    .background(YouTubeWebsitePresenter(url: watchURL, isPresented: $showingSite))
                    Link("YouTube uygulamasında veya tarayıcıda aç", destination: watchURL)
                        .font(.footnote)
                }
                if canRetry {
                    Button("Yeniden dene") {
                        status = .checking
                        error = nil
                        attempt += 1
                    }
                }
                if status == .consent || status == .embedded {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { termsLinks }
                        VStack(alignment: .leading, spacing: 8) { termsLinks }
                    }
                    .font(.footnote)
                }
            }
            .padding(.horizontal)
            .padding(.top, status == .embedded ? 0 : 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: attempt) { await checkVideo() }
    }

    @ViewBuilder private var termsLinks: some View {
        Link("YouTube Hizmet Şartları", destination: URL(string: "https://www.youtube.com/t/terms")!)
        Link("Google Gizlilik Politikası", destination: URL(string: "https://policies.google.com/privacy")!)
    }

    private var canRetry: Bool {
        if case .unavailable = status { return validID != nil }
        return error != nil
    }

    @MainActor
    private func checkVideo() async {
        guard let id = validID else {
            status = .unavailable(String(localized: "YouTube bağlantısı okunamadı. Videonun paylaşım bağlantısını yeniden ekleyebilirsin."))
            return
        }
        guard let key = Bundle.main.object(forInfoDictionaryKey: "YouTubeDataAPIKey") as? String,
              !key.isEmpty, !key.hasPrefix("$(") else {
            status = .website
            return
        }
        guard Self.acceptedPolicyThisSession else {
            status = .consent
            return
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.googleapis.com"
        components.path = "/youtube/v3/videos"
        components.queryItems = [
            URLQueryItem(name: "part", value: "id,status"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "fields", value: "items(id,status(embeddable,madeForKids))")
        ]
        guard let url = components.url else { status = .website; return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                status = .unavailable(String(localized: "Video bilgileri şu anda alınamadı. YouTube’da izleyebilir veya yeniden deneyebilirsin."))
                return
            }
            let responseData = try JSONDecoder().decode(VideoList.self, from: data)
            guard let info = responseData.items.first(where: { $0.id == id })?.status,
                  info.embeddable == true else {
                status = .unavailable(String(localized: "Bu video için uygulama içi oynatma kullanılamıyor."))
                return
            }
            // Use YouTube's own site for children's videos or an unreported status.
            // No app-side viewing history is collected on that path.
            status = info.madeForKids == false ? .embedded : .website
        } catch {
            guard !Task.isCancelled else { return }
            status = .unavailable(String(localized: "YouTube’a ulaşılamadı. İnternet bağlantını kontrol edebilirsin."))
        }
    }

    private struct VideoList: Decodable {
        let items: [Entry]
        struct Entry: Decodable {
            let id: String
            let status: Flags
        }
        struct Flags: Decodable {
            let embeddable: Bool?
            let madeForKids: Bool?
        }
    }
}

private struct YouTubeWebsitePresenter: UIViewControllerRepresentable {
    let url: URL
    @Binding var isPresented: Bool

    func makeCoordinator() -> Coordinator { Coordinator(isPresented: $isPresented) }

    func makeUIViewController(context: Context) -> UIViewController {
        let presenter = UIViewController()
        presenter.view.backgroundColor = .clear
        presenter.view.isUserInteractionEnabled = false
        return presenter
    }

    func updateUIViewController(_ presenter: UIViewController, context: Context) {
        guard isPresented, presenter.viewIfLoaded?.window != nil, !context.coordinator.open else { return }
        // Safari Services requires a direct modal presentation with system browser chrome.
        let browser = SFSafariViewController(url: url)
        browser.delegate = context.coordinator
        context.coordinator.open = true
        presenter.present(browser, animated: true)
        browser.presentationController?.delegate = context.coordinator
    }

    static func dismantleUIViewController(_ presenter: UIViewController, coordinator: Coordinator) {
        if coordinator.open { presenter.dismiss(animated: false) }
    }

    @MainActor
    final class Coordinator: NSObject, SFSafariViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
        @Binding var isPresented: Bool
        var open = false

        init(isPresented: Binding<Bool>) { _isPresented = isPresented }

        nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            Task { @MainActor [weak self] in self?.closed() }
        }
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { closed() }

        private func closed() {
            open = false
            if isPresented { isPresented = false }
        }
    }
}

private struct YouTubeFrame: UIViewRepresentable {
    let videoID: String
    let position: Double
    let paused: Bool
    let save: (Double) -> Void
    let reportError: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(save: save, reportError: reportError) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "playback")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.accessibilityLabel = String(localized: "YouTube video oynatıcısı")

        // Only an ASCII video ID, a bounded integer and an app-owned HTTPS origin
        // reach this document. Titles and user-provided URLs never enter the HTML.
        guard let bundleID = Bundle.main.bundleIdentifier?.lowercased(),
              bundleID.range(of: "^[a-z0-9.-]+$", options: .regularExpression) != nil,
              let baseURL = URL(string: "https://" + bundleID + "/") else {
            DispatchQueue.main.async { reportError(String(localized: "YouTube uygulamanın oynatıcı kimliğini doğrulayamadı.")) }
            return view
        }
        let origin = "https://" + bundleID
        let start = position.isFinite && position > 0 ? Int(min(position, Double(Int32.max))) : 0
        let html = """
        <!doctype html><html><head>
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body,iframe{margin:0;width:100%;height:100%;border:0;background:#000;display:block}</style>
        </head><body>
        <iframe id="video" title="YouTube" allow="autoplay; encrypted-media; fullscreen"
          allowfullscreen referrerpolicy="strict-origin-when-cross-origin"
          src="https://www.youtube-nocookie.com/embed/\(videoID)?enablejsapi=1&amp;playsinline=1&amp;origin=\(origin)&amp;start=\(start)"></iframe>
        <script>
        let player;
        const send = (event,value) => window.webkit.messageHandlers.playback.postMessage({event,value});
        function reportTime() {
          if (!player || !player.getPlayerState) return;
          const state = player.getPlayerState();
          if (state !== 1 && state !== 2) return;
          const time = player.getCurrentTime();
          if (Number.isFinite(time)) send('time', Math.floor(time));
        }
        function onYouTubeIframeAPIReady() {
          player = new YT.Player('video', {events:{
            onReady: () => send('ready',0),
            onError: e => send('error',e.data),
            onStateChange: e => { if (e.data === 0) send('time',0); else reportTime(); }
          }});
        }
        function pausePlayback() {
          if (player && player.pauseVideo) { reportTime(); player.pauseVideo(); }
        }
        setInterval(reportTime,4000);
        document.addEventListener('visibilitychange',() => { if (document.hidden) pausePlayback(); });
        </script><script src="https://www.youtube.com/iframe_api"></script>
        </body></html>
        """
        context.coordinator.startTimeout()
        view.loadHTMLString(html, baseURL: baseURL)
        return view
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard paused != context.coordinator.wasPaused else { return }
        if paused {
            webView.evaluateJavaScript("if (typeof pausePlayback === 'function') pausePlayback()")
        }
        // Cover the whole document even if the iframe's API is still starting.
        webView.setAllMediaPlaybackSuspended(paused, completionHandler: nil)
        context.coordinator.wasPaused = paused
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "playback")
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.pauseAllMediaPlayback(completionHandler: nil)
        webView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
        let save: (Double) -> Void
        let reportError: (String?) -> Void
        var wasPaused = false
        private var active = true
        private var timeout: Task<Void, Never>?
        private var lastTime: Double?

        init(save: @escaping (Double) -> Void, reportError: @escaping (String?) -> Void) {
            self.save = save
            self.reportError = reportError
        }

        func startTimeout() {
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { return }
                self?.reportFailure(String(localized: "YouTube’a ulaşılamadı. İnternet bağlantını kontrol edebilirsin."))
            }
        }

        func stop() {
            active = false
            timeout?.cancel()
        }

        private func reportFailure(_ reason: String) {
            timeout?.cancel()
            guard active else { return }
            reportError(reason)
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard active, message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
                  let event = body["event"] as? String, let value = body["value"] as? NSNumber else { return }
            switch event {
            case "ready":
                timeout?.cancel()
                reportError(nil)
            case "time":
                let time = value.doubleValue
                if time.isFinite, time >= 0, time != lastTime {
                    lastTime = time
                    save(time)
                }
            case "error":
                switch value.intValue {
                case 2: reportFailure(String(localized: "YouTube bağlantısı okunamadı. Videonun paylaşım bağlantısını yeniden ekleyebilirsin."))
                case 5: reportFailure(String(localized: "Bu video için uygulama içi oynatma kullanılamıyor."))
                case 100: reportFailure(String(localized: "Video silinmiş, gizli veya erişime kapalı olabilir."))
                case 101, 150: reportFailure(String(localized: "Yayıncı bu videonun başka uygulamalarda oynatılmasına izin vermiyor."))
                case 153: reportFailure(String(localized: "YouTube uygulamanın oynatıcı kimliğini doğrulayamadı."))
                default: reportFailure(String(localized: "YouTube oynatma hatası") + " (\(value.intValue)).")
                }
            default: break
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled {
                reportFailure(String(localized: "YouTube’a ulaşılamadı. İnternet bağlantını kontrol edebilirsin."))
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled {
                reportFailure(String(localized: "YouTube oynatıcısı yüklenemedi."))
            }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            reportFailure(String(localized: "İçerik açılamadı. Yeniden dene."))
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard action.targetFrame?.isMainFrame == true, let url = action.request.url,
                  url.scheme != "about", url.host?.lowercased() != Bundle.main.bundleIdentifier?.lowercased() else {
                decisionHandler(.allow)
                return
            }
            if action.navigationType == .linkActivated { openLink(url) }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.navigationType == .linkActivated, let url = action.request.url { openLink(url) }
            return nil
        }

        private func openLink(_ url: URL) {
            if ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
            }
        }
    }
}
