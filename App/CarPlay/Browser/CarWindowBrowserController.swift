import Combine
import UIKit
import WebKit

@MainActor
final class CarWindowBrowserController: UIViewController {
    private enum Screen { case confirm, closed, browser }
    private enum Input { case address, googleSearch, youTubeSearch }
    private var screen: Screen = .confirm
    private var destination: CarDestination = .home
    private var navigationBar: CarNavigationBar?
    private var hostedContent: UIViewController?
    private var streamPlayer: StreamPlayerViewController?
    private var streamGeneration: UUID?
    private var suspendedPageURL: URL?
    private var pendingBrowserOpen: Task<Void, Never>?
    private var favoriteChanges: AnyCancellable?
    private let layout = UIStackView()
    private var media = CarBrowserMedia()
    private lazy var keyboard = CarKeyboardOverlay(host: view, content: layout)
    private var browserPage: CarBrowserPageView?
    private var browserTab: BrowserTab?
    private var tabChanges: AnyCancellable?
    private var sceneChanges: AnyCancellable?
    private var playerChanges: AnyCancellable?
    private var audioError: String?
    private var stalledPage: URL?
    private var videoFillError: String?
    private var isVideoStretched = false
    private var restoreVideoButton: UIButton?

    private let customLibrary: IPTVStore?

    init(library: IPTVStore? = nil) {
        customLibrary = library
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = CarDashboardPalette.ink
        view.tintColor = CarDashboardPalette.accent
        layout.translatesAutoresizingMaskIntoConstraints = false
        layout.axis = .vertical
        layout.spacing = 2
        view.addSubview(layout)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 4),
            layout.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -4),
            layout.topAnchor.constraint(equalTo: guide.topAnchor),
            layout.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
        sceneChanges = NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)
            .sink { [weak self] note in
                guard let self, let scene = note.object as? UIScene, scene === self.viewIfLoaded?.window?.windowScene else { return }
                self.resetForInactivity()
            }
        PlaybackDiagnostics.record(.carActive)
        let center = NotificationCenter.default
        playerChanges = center.publisher(for: CarVideoPlayer.willTakePlayback)
            .merge(with: center.publisher(for: CarVideoPlayer.phoneWillTakePlayback))
            .merge(with: center.publisher(for: ScreenCastSession.willStart))
            .sink { [weak self] note in
                guard let self, (note.object as? CarWindowBrowserController) !== self else { return }
                self.browserTab?.webView.pauseAllMediaPlayback(completionHandler: nil)
                if note.name == ScreenCastSession.willStart {
                    self.closeStream()
                    if self.screen == .browser { self.selectDestination(.cast) }
                }
                self.media.releaseAudio()
            }
        favoriteChanges = BrowserFavorites.shared.$entries.receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, let tab = self.browserTab else { return }
            self.updatePage(tab)
        }
        render()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        PlaybackDiagnostics.record(.memory)
        IPTVArtworkView.releaseCachedImages()
        retireHiddenBrowser()
    }

    func resetForInactivity() {
        cancelBrowserOpen()
        PlaybackDiagnostics.record(.carReset)
        if let web = browserTab?.webView {
            NSLog("CarPlayVideo browser reset, fullscreen=%ld", web.fullscreenState.rawValue)
        }
        if isViewLoaded { keyboard.dismiss() }
        closeStream()
        ScreenCastSession.shared.stop()
        removeHostedContent()
        closeTab()
        media.resetChannelHandoff()
        suspendedPageURL = nil
        screen = .confirm
        destination = .home
        if isViewLoaded { render() }
    }

    // Keep the URL in memory only. A suspended video page can otherwise retain
    // video surfaces and compete with the channel player for the same resources.
    private func retireHiddenBrowser() {
        guard browserPage == nil, let tab = browserTab else { return }
        if !tab.isHome { suspendedPageURL = tab.url }
        let hidden = navigationBar?.isHidden
        closeTab()
        if let hidden { navigationBar?.isHidden = hidden }
    }

    @discardableResult
    private func closeTab(waitForPage: Bool = false) -> ClosingCarPage? {
        let oldTab = browserTab
        browserTab = nil
        tabChanges = nil
        media.detach()
        setVideoStretched(false, error: nil)
        oldTab?.retire()
        // The page toolbar captures the tab it was built for.
        browserPage?.removeFromSuperview()
        browserPage = nil
        var closing: ClosingCarPage?
        if let web = oldTab?.webView {
            if waitForPage { closing = ClosingCarPage(web) }
            else { web.closeAllMediaPresentations(completionHandler: nil) }
            web.removeFromSuperview()
        }
        audioError = nil
        stalledPage = nil
        media.releaseAudio()
        return closing
    }

    private func isShowing(_ web: WKWebView) -> Bool {
        screen == .browser && destination == .browser && browserPage != nil &&
            browserTab?.webView === web
    }

    private func takeAudio(for web: WKWebView) {
        media.takeAudio(owner: self, isCurrent: { [weak self, weak web] in
            guard let self, let web else { return false }
            return self.isShowing(web) && self.hostedContent == nil && self.streamPlayer == nil &&
                self.browserTab?.isHome == false && web.window?.windowScene?.activationState == .foregroundActive
        }, completion: { [weak self, weak web] success in
            guard let self, let web, self.isShowing(web), let tab = self.browserTab else { return }
            if success {
                self.audioError = nil
            } else {
                PlaybackDiagnostics.record(.audioError)
                self.media.restoreVideo()
                web.pauseAllMediaPlayback(completionHandler: nil)
                self.audioError = String(localized: "Araç ses çıkışı açılamadı. Bağlantıyı kontrol edip yeniden deneyin.")
            }
            self.updatePage(tab)
        })
    }

    private func changeScreen(_ next: Screen) {
        screen = next
        render()
    }

    private func render() {
        removeHostedContent()
        layout.arrangedSubviews.forEach { $0.removeFromSuperview() }
        browserPage = nil
        navigationBar = nil
        switch screen {
        case .confirm:
            layout.addArrangedSubview(CarStartView(
                parked: { [weak self] in self?.changeScreen(.browser) },
                audioOnly: { [weak self] in self?.changeScreen(.closed) }
            ))
        case .closed:
            layout.addArrangedSubview(CarStartView(
                playLink: { [weak self] in self?.askForMediaLink() },
                channels: { [weak self] in self?.showChannels() },
                changeMode: { [weak self] in self?.resetForInactivity() }
            ))
        case .browser:
            let navigation = CarNavigationBar(selected: destination) { [weak self] in self?.selectDestination($0) }
            navigationBar = navigation
            layout.addArrangedSubview(navigation)
            switch destination {
            case .cast:
                let cast = ScreenCastViewController(onClose: { [weak self] in self?.selectDestination(.home) })
                cast.onFullscreenChange = { [weak self] full in self?.navigationBar?.isHidden = full }
                host(cast)
            case .favorites:
                layout.addArrangedSubview(CarFavoritesView(open: { [weak self] in self?.open($0) },
                    channels: { [weak self] in self?.showChannels(favoritesOnly: true) }))
            case .browser where pendingBrowserOpen != nil:
                let loading = UILabel()
                loading.accessibilityIdentifier = "carWindow.waitingForStream"
                loading.text = String(localized: "Yükleniyor…")
                loading.textColor = CarDashboardPalette.muted
                loading.textAlignment = .center
                layout.addArrangedSubview(loading)
            case .browser where browserTab?.isHome == false:
                if let browserTab { showPage(browserTab) }
            case .home, .browser:
                let home = CarBrowserHome(open: { [weak self] url in
                    guard let self else { return }
                    if url.host == "www.google.com", url.path == "/" { self.ask(.googleSearch) }
                    else if url.host == "www.youtube.com", url.path == "/" {
                        self.open(CarBrowserPreferences.youTubeHomeURL)
                    }
                    else { self.open(url) }
                }, address: { [weak self] in self?.ask(.address) },
                   mode: { [weak self] in self?.resetForInactivity() },
                   channels: { [weak self] in self?.showChannels() },
                   playLink: { [weak self] in self?.askForMediaLink() })
                layout.addArrangedSubview(home)
            }
        }
    }

    private func cancelBrowserOpen() {
        pendingBrowserOpen?.cancel()
        pendingBrowserOpen = nil
    }

    private func open(_ url: URL, continuingSearch: Bool = false, recoveringPlayback: Bool = false) {
        guard screen == .browser, streamPlayer == nil, BrowserAddress.isWebURL(url) else { return }
        cancelBrowserOpen()
        media.cancelAudioRequest()
        // A dashboard shortcut, address, favorite or link from another site is
        // an entry. Keep searches and normal navigation inside the YouTube tab.
        let fresh = CarYouTubeSearchBridge.isYouTubePage(url) &&
            !(continuingSearch && CarYouTubeSearchBridge.isYouTubePage(browserTab?.url))
        let closing = fresh && browserTab != nil ? closeTab(waitForPage: true) : nil
        if closing != nil || (browserTab == nil && StreamPlaybackEngine.retiringPlayer != nil) {
            destination = .browser
            suspendedPageURL = url
            PlaybackDiagnostics.record(closing == nil ? .waitForStream : .closingWebVideo)
            pendingBrowserOpen = Task { @MainActor [weak self] in
                await closing?.finish()
                while let previous = StreamPlaybackEngine.retiringPlayer {
                    guard !Task.isCancelled else { return }
                    await previous.value
                }
                guard !Task.isCancelled, let self else { return }
                self.pendingBrowserOpen = nil
                guard self.screen == .browser, self.destination == .browser, self.streamPlayer == nil,
                      self.suspendedPageURL == url else { return }
                self.loadPage(url, freshYouTube: fresh, recoveringPlayback: recoveringPlayback)
            }
            render()
            return
        }
        loadPage(url, freshYouTube: fresh, recoveringPlayback: recoveringPlayback)
    }

    private func loadPage(_ url: URL, freshYouTube: Bool, recoveringPlayback: Bool) {
        stalledPage = nil
        if freshYouTube {
            media = media.freshYouTubeSession(recoveringPlayback: recoveringPlayback)
            PlaybackDiagnostics.record(.freshYouTube)
        }
        suspendedPageURL = nil
        let changingSection = destination != .browser || hostedContent != nil
        destination = .browser
        media.restoreVideo()
        videoFillError = nil
        audioError = nil
        let activeTab: BrowserTab
        if let browserTab {
            activeTab = browserTab
            activeTab.setActive(true)
        } else {
            // A new tab is already active. Calling setActive on its empty
            // home page would suspend WebKit immediately before opening it.
            activeTab = BrowserTab(isParkedCarTab: true, allowsElementFullscreen: true)
            browserTab = activeTab
            activeTab.onExternalYouTubeLink = { [weak self, weak activeTab] target in
                guard let self, let activeTab, self.browserTab === activeTab,
                      self.isShowing(activeTab.webView), self.hostedContent == nil else { return }
                self.open(target)
            }
            activeTab.onWebProcessLoss = { [weak self, weak activeTab] in
                guard let self, let activeTab, self.browserTab === activeTab else { return }
                self.media.restoreVideo()
                self.media.releaseAudio()
                self.setVideoStretched(false, error: nil)
            }
            tabChanges = activeTab.objectWillChange.receive(on: RunLoop.main).sink { [weak self, weak activeTab] _ in
                guard let self, let activeTab, self.browserTab === activeTab, self.screen == .browser else { return }
                self.updatePage(activeTab)
            }
        }
        observeMedia(in: activeTab.webView, navigationStarted: false)
        activeTab.open(url)
        observeMedia(in: activeTab.webView, navigationStarted: true)
        if changingSection || browserPage == nil { render() }
        else { updatePage(activeTab) }
    }

    private func observeMedia(in web: WKWebView, navigationStarted: Bool) {
        media.observe(web, navigationStarted: navigationStarted, onPlayback: { [weak self] in
            self?.takeAudio(for: $0)
        }, onYouTubeSearch: { [weak self] web in
            guard let self, self.isShowing(web) else { return }
            self.ask(.youTubeSearch)
        }, onFocus: { [weak self] web, active, error in
            guard let self else { return }
            guard self.isShowing(web), self.streamPlayer == nil, self.hostedContent == nil else {
                if active { self.media.restoreVideo() }
                return
            }
            self.setVideoStretched(active, error: error)
        }, onPlaybackStall: { [weak self] web, stalled in
            guard let self, self.isShowing(web), self.streamPlayer == nil, self.hostedContent == nil,
                  let tab = self.browserTab, !tab.isLoading else { return }
            self.stalledPage = stalled && web.url?.path == "/watch" ? web.url : nil
            self.updatePage(tab)
        })
    }

    private func setVideoStretched(_ stretched: Bool, error: String?) {
        if stretched != isVideoStretched { PlaybackDiagnostics.record(stretched ? .focused : .focusEnded) }
        if error != nil { PlaybackDiagnostics.record(.focusFailed) }
        isVideoStretched = stretched
        videoFillError = error
        navigationBar?.isHidden = stretched
        restoreVideoButton?.removeFromSuperview()
        restoreVideoButton = nil
        if stretched, isViewLoaded {
            // The small disc leaves subtitles and the picture clear. The entire corner accepts taps.
            let restore = UIButton(type: .custom)
            restore.accessibilityLabel = String(localized: "Sayfaya dön")
            restore.accessibilityIdentifier = "carWindow.restoreVideo"
            restore.addAction(UIAction { [weak self] _ in self?.media.restoreVideo() }, for: .touchUpInside)
            let disc = UIImageView(image: UIImage(systemName: "chevron.backward",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)))
            disc.contentMode = .center
            disc.tintColor = .white
            disc.backgroundColor = .black.withAlphaComponent(0.62)
            disc.layer.cornerRadius = 12
            disc.layer.borderWidth = 0.6
            disc.layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor
            disc.translatesAutoresizingMaskIntoConstraints = false
            restore.addSubview(disc)
            restore.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(restore)
            let guide = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                restore.topAnchor.constraint(equalTo: guide.topAnchor),
                restore.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
                restore.widthAnchor.constraint(equalToConstant: 44),
                restore.heightAnchor.constraint(equalToConstant: 44),
                disc.widthAnchor.constraint(equalToConstant: 24),
                disc.heightAnchor.constraint(equalToConstant: 24),
                disc.topAnchor.constraint(equalTo: restore.topAnchor, constant: 7),
                disc.trailingAnchor.constraint(equalTo: restore.trailingAnchor, constant: -8)
            ])
            restoreVideoButton = restore
        }
        if let browserTab { updatePage(browserTab) }
    }

    private func showPage(_ tab: BrowserTab) {
        let page = CarBrowserPageView(actions: .init(
            back: { [weak self, weak tab] in
                guard let self, let tab else { return }
                self.media.restoreVideo()
                tab.goBack()
                if tab.isHome { self.closeTab(); self.render() }
            },
            home: { [weak self] in self?.selectDestination(.home) },
            address: { [weak self] in self?.ask(.address) },
            favorite: { [weak tab] in
                guard let tab, let url = tab.url else { return }
                BrowserFavorites.shared.toggle(title: tab.title, url: url)
            },
            search: { [weak self, weak tab] in
                self?.ask(CarYouTubeSearchBridge.isYouTubePage(tab?.url) ? .youTubeSearch : .googleSearch)
            },
            fillVideo: { [weak self] in
                self?.videoFillError = nil
                self?.media.stretchVideo()
            },
            changeMode: { [weak self] in self?.resetForInactivity() },
            retry: { [weak self, weak tab] in
                guard let self, let tab, self.isShowing(tab.webView), self.streamPlayer == nil,
                      self.hostedContent == nil, !self.keyboard.isPresented,
                      tab.webView.window?.windowScene?.activationState == .foregroundActive else { return }
                let recover = self.stalledPage != nil && self.stalledPage == tab.url
                // A delayed tap must not replace a page that resumed or navigated away.
                guard recover || self.audioError != nil || self.videoFillError != nil || tab.errorMessage != nil else { return }
                self.media.restoreVideo()
                self.audioError = nil
                if let url = tab.url, CarYouTubeSearchBridge.isYouTubePage(url) {
                    if recover { PlaybackDiagnostics.record(.webRetry) }
                    self.open(url, recoveringPlayback: recover)
                } else { tab.reload() }
            }
        ))
        browserPage = page
        layout.addArrangedSubview(page)
        updatePage(tab)
    }

    private func updatePage(_ tab: BrowserTab) {
        guard let browserPage, !tab.isHome else { return }
        // Cancel pending frame probes as well as an active stretch on navigation.
        if tab.isLoading || tab.url != stalledPage || tab.errorMessage != nil { stalledPage = nil }
        if tab.isLoading { media.restoreVideo() }
        media.update(for: tab.webView)
        let favorite = tab.url.map { BrowserFavorites.shared.contains($0) } ?? false
        browserPage.update(tab, favorite: favorite, stretched: isVideoStretched,
                           error: tab.errorMessage ?? audioError ?? videoFillError,
                           playbackStalled: stalledPage != nil)
        restoreVideoButton?.accessibilityValue = browserPage.pageDescription
    }

    private func ask(_ input: Input) {
        guard screen == .browser, !keyboard.isPresented else { return }
        let address = input == .address
        let initial = (address && destination == .browser) ? browserTab?.url?.absoluteString ?? "" : ""
        let placeholder = address ? "Adres veya Google araması yazın" :
            (input == .youTubeSearch ? "YouTube’da arayın" : "Google’da arayın")
        keyboard.present(initial: initial, placeholder: placeholder, actionTitle: address ? "Git" : "Ara") { [weak self] text in
            guard let self, self.screen == .browser, self.keyboard.isPresented else { return false }
            let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return false }
            let url: URL?
            if address {
                url = query.lowercased() == "youtube" ? CarBrowserPreferences.youTubeHomeURL : BrowserAddress.resolve(query)
            } else if input == .youTubeSearch {
                url = CarYouTubeSearchBridge.resultsURL(for: query)
            } else {
                url = BrowserAddress.googleSearchURL(for: query)
            }
            guard let url else { return false }
            self.keyboard.dismiss()
            self.open(url, continuingSearch: input == .youTubeSearch)
            return true
        }
    }

    private func selectDestination(_ next: CarDestination) {
        guard screen == .browser, !keyboard.isPresented else { return }
        if pendingBrowserOpen != nil {
            guard next != .browser else { return }
            cancelBrowserOpen()
        }
        if next == .browser, browserTab == nil, let suspendedPageURL, BrowserAddress.isWebURL(suspendedPageURL) {
            open(suspendedPageURL)
            return
        }
        if next == .cast, destination == .cast, hostedContent is ScreenCastViewController { return }
        media.restoreVideo()
        browserTab?.setActive(next == .browser)
        if next != .browser {
            stalledPage = nil
            media.releaseAudio()
        }
        destination = next
        render()
    }

    private func host(_ controller: UIViewController) {
        hostedContent = controller
        addChild(controller)
        layout.addArrangedSubview(controller.view)
        controller.didMove(toParent: self)
    }

    private func removeHostedContent() {
        guard let controller = hostedContent else { return }
        controller.willMove(toParent: nil)
        controller.view.removeFromSuperview()
        controller.removeFromParent()
        hostedContent = nil
    }

    private func showChannels(favoritesOnly: Bool = false) {
        guard screen == .browser || screen == .closed else { return }
        media.restoreVideo()
        browserTab?.setActive(false)
        media.releaseAudio()
        PlaybackDiagnostics.record(.library)
        // Keep the current navigation bar and tab while the library is open.
        removeHostedContent()
        for item in layout.arrangedSubviews where item !== navigationBar { item.removeFromSuperview() }
        browserPage = nil
        let channels = IPTVLibraryViewController(store: customLibrary ?? .shared, favoritesOnly: favoritesOnly, requestText: { [weak self] title, done in
            self?.keyboard.requestText(title, completion: done)
        }, onPlay: { [weak self] channel in
            self?.playStream(channel.url, title: channel.name, channelID: channel.id)
        })
        host(channels)
        if screen == .closed {
            let back = CarWindowButton.make(String(localized: "Geri"), "audioBack", systemImage: "chevron.backward") { [weak self] in self?.render() }
            back.heightAnchor.constraint(equalToConstant: 32).isActive = true
            layout.insertArrangedSubview(back, at: 0)
        }
    }

    private func askForMediaLink() {
        keyboard.requestText("Video veya canlı yayın bağlantısı") { [weak self] value in
            guard let self, let value else { return }
            do {
                let url = try MediaLink.parse(value)
                self.playStream(url, title: url.host ?? String(localized: "Bağlantı"))
            } catch {
                let alert = UIAlertController(title: String(localized: "Bağlantı açılamadı"), message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Tamam"), style: .cancel))
                self.present(alert, animated: true)
            }
        }
    }

    private func playStream(_ url: URL, title: String, channelID: String? = nil) {
        guard screen == .browser || screen == .closed, streamPlayer == nil else { return }
        media.restoreVideo()
        media.releaseAudio()
        browserTab?.setActive(false)
        if let library = hostedContent as? IPTVLibraryViewController {
            library.setPlaybackCover(true)
            retireHiddenBrowser()
        }
        let generation = UUID()
        streamGeneration = generation
        let player = StreamPlayerViewController(url: url, title: title, audioOnly: screen == .closed, channelID: channelID,
            embeddedCarChannel: screen == .browser && channelID != nil, history: customLibrary,
            onClose: { [weak self] in
                guard let self, self.streamGeneration == generation else { return }
                self.closeStream()
            })
        streamPlayer = player
        addChild(player)
        player.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(player.view)
        NSLayoutConstraint.activate([
            player.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            player.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            player.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            player.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        player.didMove(toParent: self)
        layout.accessibilityElementsHidden = true
    }

    private func closeStream() {
        guard let player = streamPlayer else { return }
        streamGeneration = nil
        streamPlayer = nil
        player.stop()
        // Browsing the catalogue or cancelling a queued channel must not change the browser.
        if player.activatedCarChannel { media.didCloseChannel() }
        player.willMove(toParent: nil)
        player.viewIfLoaded?.removeFromSuperview()
        player.removeFromParent()
        (hostedContent as? IPTVLibraryViewController)?.setPlaybackCover(false)
        if screen == .browser, destination == .browser, hostedContent == nil, browserPage != nil {
            browserTab?.setActive(true)
        }
        layout.accessibilityElementsHidden = false
    }
}

// Retain the outgoing view only until WebKit has acknowledged both requests.
// A lost WebContent process must never leave navigation waiting indefinitely.
@MainActor
private final class ClosingCarPage {
    private var web: WKWebView?
    private var remaining = 2

    init(_ web: WKWebView) {
        self.web = web
        web.pauseAllMediaPlayback { [weak self] in self?.acknowledge() }
        web.closeAllMediaPresentations { [weak self] in self?.acknowledge() }
    }

    private func acknowledge() {
        remaining -= 1
        if remaining == 0 { web = nil }
    }

    func finish() async {
        let deadline = ContinuousClock.now + .milliseconds(900)
        while web != nil, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
        }
        web = nil
    }
}
