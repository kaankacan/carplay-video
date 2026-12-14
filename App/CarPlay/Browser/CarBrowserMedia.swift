import AVFoundation
import Combine
import WebKit

@MainActor
final class CarBrowserMedia {
    private weak var observedWeb: WKWebView?
    private var needsCurrentDocumentObserver = false
    private var videoFocus: CarVideoFocus?
    private var youTubeSearch: CarYouTubeSearchBridge?
    private enum Output { case idle, native, webKit }
    private var output: Output = .idle
    private enum AudioPolicy { case native, afterChannel, playbackRetry }
    private var policy: AudioPolicy = .native
    private var progressProbe: UUID?
    private var trackFreshEntry = false
    private var hasObservedPage = false
    private var interruptions: AnyCancellable?

    private var audioRequest: Task<Void, Never>?
    private let activate: () throws -> Void
    private let deactivate: () -> Void

    init(activate: @escaping () throws -> Void = {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try session.setActive(true)
    }, deactivate: @escaping () -> Void = {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }) {
        self.activate = activate
        self.deactivate = deactivate
        let center = NotificationCenter.default
        interruptions = center.publisher(for: AVAudioSession.interruptionNotification)
            .filter { note in
                (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue ==
                    AVAudioSession.InterruptionType.began.rawValue
            }
            .merge(with: center.publisher(for: AVAudioSession.mediaServicesWereResetNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.policy == .native,
                      self.output == .native || self.audioRequest != nil else { return }
                // An interruption can precede both real progress and a stall.
                // Let the read-only probe finish for this page.
                self.audioRequest?.cancel()
                self.audioRequest = nil
                // The next real play event must reactivate the interrupted session.
                self.output = .idle
                PlaybackDiagnostics.record(.audioLost)
            }
    }

    func observe(_ web: WKWebView, navigationStarted: Bool,
                 onPlayback: @escaping (WKWebView) -> Void,
                 onYouTubeSearch: @escaping (WKWebView) -> Void,
                 onFocus: @escaping (WKWebView, Bool, String?) -> Void,
                 onPlaybackStall: @escaping (WKWebView, Bool) -> Void = { _, _ in }) {
        guard observedWeb !== web else { return }
        detach()
        observedWeb = web
        hasObservedPage = true
        // Video focus can temporarily use its own scale.
        web.pageZoom = CarBrowserPreferences.pageScale
        needsCurrentDocumentObserver = navigationStarted
        WindowMediaStart.observe(web, started: onPlayback) { [weak self] web, stalled in
            guard let self, self.observedWeb === web,
                  web.window?.windowScene?.activationState == .foregroundActive else { return }
            // iOS can clear native ownership before the stall deadline. Still
            // offer a user-initiated retry, without fighting an interruption.
            onPlaybackStall(web, stalled)
            guard stalled, self.output == .native, self.audioRequest == nil else { return }
            // A delayed VLC or route interruption can leave the ownership flag
            // set even though the system no longer has a usable output route.
            // Reassert it once. Never reload, seek, unpause, or replace the video.
            PlaybackDiagnostics.record(.webStall)
            do { try self.activate() }
            catch {
                self.output = .idle
                PlaybackDiagnostics.record(.audioError)
            }
        }
        youTubeSearch = CarYouTubeSearchBridge(web: web) { [weak self, weak web] in
            guard let web, self?.observedWeb === web else { return }
            onYouTubeSearch(web)
        }
        videoFocus = CarVideoFocus(web: web) { [weak self, weak web] active, error in
            guard let web, self?.observedWeb === web else { return }
            onFocus(web, active, error)
        }
    }

    func update(for web: WKWebView) {
        guard observedWeb === web, needsCurrentDocumentObserver, !web.isLoading, web.url != nil else { return }
        needsCurrentDocumentObserver = false
        WindowMediaStart.observeCurrentDocument(in: web)
        videoFocus?.observeCurrentDocument()
        youTubeSearch?.observeCurrentDocument()
    }

    func stretchVideo() { videoFocus?.stretch() }

    func restoreVideo() { videoFocus?.restore() }

    func detach() {
        cancelAudioRequest()
        videoFocus?.detach()
        videoFocus = nil
        youTubeSearch?.detach()
        youTubeSearch = nil
        if let observedWeb { WindowMediaStart.stopObserving(observedWeb) }
        observedWeb = nil
        needsCurrentDocumentObserver = false
    }

    // Keep the handoff policy for ordinary browsing until a new session starts.
    func didCloseChannel() {
        releaseAudio()
        policy = .afterChannel
    }

    func freshYouTubeSession(recoveringPlayback: Bool = false) -> CarBrowserMedia {
        // Cold launch already has a clean observer. A previous page or channel
        // needs its own teardown, even if the old view has already gone away.
        let next: CarBrowserMedia
        if !hasObservedPage, policy == .native, output == .idle, audioRequest == nil {
            next = self
        } else {
            interruptions?.cancel()
            detach()
            releaseAudio()
            next = CarBrowserMedia(activate: activate, deactivate: deactivate)
        }
        // A confirmed stall and explicit Retry get a new view with WebKit
        // managing its own sound. A normal shortcut keeps the original policy.
        if recoveringPlayback { next.policy = .playbackRetry }
        next.trackFreshEntry = true
        return next
    }

    func resetChannelHandoff() {
        releaseAudio()
        policy = .native
    }

    func cancelAudioRequest() {
        progressProbe = nil
        audioRequest?.cancel()
        audioRequest = nil
    }

    func takeAudio(owner: AnyObject, isCurrent: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        guard isCurrent(), audioRequest == nil else { return }
        if output != .idle {
            if output == .webKit || trackFreshEntry { checkProgress() }
            completion(true)
            return
        }

        // Claiming the audio route can itself close another stream, including
        // one on the phone. Check the retirement task *after* both notifications.
        let center = NotificationCenter.default
        center.post(name: CarVideoPlayer.phoneWillTakePlayback, object: owner)
        center.post(name: CarVideoPlayer.willTakePlayback, object: owner)
        guard isCurrent() else { return }
        audioRequest = Task { @MainActor [weak self] in
            defer { if !Task.isCancelled { self?.audioRequest = nil } }
            for attempt in 0...1 {
                while let previous = StreamPlaybackEngine.retiringPlayer {
                    guard !Task.isCancelled else { return }
                    await previous.value
                }
                guard !Task.isCancelled, let self, isCurrent() else { return }
                if self.policy != .native {
                    // WebKit activates its own media session. Once the channel is
                    // retired, don't preempt it on each play, preview or retry.
                    self.output = .webKit
                    if self.policy == .afterChannel { PlaybackDiagnostics.record(.webManaged) }
                    self.checkProgress()
                    completion(true)
                    return
                }
                do {
                    try self.activate()
                    self.output = .native
                    PlaybackDiagnostics.record(.webPlayback)
                    if self.trackFreshEntry { self.checkProgress() }
                    completion(true)
                    return
                } catch {
                    if attempt == 1 { completion(false); return }
                    // The output can be busy for one turn after closing VLC.
                    do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                }
            }
        }
    }

    func releaseAudio() {
        cancelAudioRequest()
        let previous = output
        output = .idle
        if previous == .native { deactivate() }
    }

    // A play request alone says nothing about frame progress. Read only a
    // boolean from the current document. Never resume, reload, or change audio.
    private func checkProgress() {
        guard let web = observedWeb else { return }
        let probe = UUID()
        progressProbe = probe
        web.callAsyncJavaScript(Self.progressCheck, arguments: [:], in: nil, in: .defaultClient) { [weak self, weak web] result in
            guard let self, let web, self.observedWeb === web, self.progressProbe == probe,
                  case let .success(value) = result,
                  let advanced = value as? Bool else { return }
            PlaybackDiagnostics.record(advanced ? .webAdvanced : .webStationary)
        }
    }

    private static let progressCheck = #"""
    const youtube = /(^|\.)youtube\.com$/i.test(location.hostname);
    const eligible = v => {
      if (v.paused || v.ended || v.clientWidth <= 0 || v.clientHeight <= 0) return false;
      if (!youtube) return true;
      if (v.muted || v.volume === 0) return false;
      if (location.pathname !== '/watch') return true;
      const player = v.closest('#movie_player');
      return player && !player.matches('.ad-showing, .ad-interrupting');
    };
    const video = Array.from(document.querySelectorAll('video'))
      .filter(eligible)
      .sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
    if (!video) return null;
    const time = video.currentTime, source = video.currentSrc, page = location.href;
    await new Promise(resolve => setTimeout(resolve, 4000));
    if (!video.isConnected || !eligible(video) || video.seeking || video.error ||
        (source && video.currentSrc !== source) || location.href !== page || document.visibilityState !== 'visible') return null;
    return video.currentTime - time > 0.1;
    """#
}

@MainActor
private final class WindowMediaStart: NSObject, WKScriptMessageHandler {
    private let started: (WKWebView) -> Void
    private let stalled: (WKWebView, Bool) -> Void
    private static let name = "carPlayVideoMediaStarted"
    private static let source = #"""
    if (!globalThis.carPlayVideoObservesMedia) {
      globalThis.carPlayVideoObservesMedia = true;
      let timer, stalledMedia, stalledTime;
      const notify = event => window.webkit.messageHandlers.carPlayVideoMediaStarted?.postMessage(event);
      const clear = () => {
        clearTimeout(timer);
        timer = undefined;
        if (!stalledMedia) return;
        for (const name of ['timeupdate', 'pause', 'ended', 'emptied'])
          document.removeEventListener(name, clearStall, true);
        stalledMedia = undefined;
        notify('cleared');
      };
      const clearStall = event => {
        if (!event.isTrusted || event.target !== stalledMedia) return;
        if (event.type !== 'timeupdate' || Math.abs(stalledMedia.currentTime - stalledTime) > 0.1) clear();
      };
      const youtube = /(^|\.)youtube\.com$/i.test(location.hostname);
      const waitingForSound = youtube ? new WeakSet() : null;
      const silent = media => media.muted || media.volume === 0;
      const startPlayback = event => {
        const media = event.target;
        if (!event.isTrusted || !(media instanceof HTMLMediaElement) || media.paused) return;
        if (youtube) {
          // A muted preview must not claim the car's audio. Unmuting a
          // playing video may only deliver volumechange, without a new play.
          if (event.type === 'volumechange' &&
              (!waitingForSound.has(media) || !media.isConnected || media.ended)) return;
          if (silent(media)) { waitingForSound.add(media); return; }
          waitingForSound.delete(media);
        }
        if (stalledMedia === media) clear();
        notify('start');
        if (window !== window.top || !youtube ||
            location.pathname !== '/watch' || !(media instanceof HTMLVideoElement)) return;
        const player = media.closest('#movie_player');
        if (!player || player.matches('.ad-showing, .ad-interrupting')) return;
        clear();
        const id = new URL(location.href).searchParams.get('v');
        const start = media.currentTime, source = media.currentSrc;
        if (!id) return;
        timer = setTimeout(() => {
          timer = undefined;
          if (!media.isConnected || media.paused || media.ended || media.seeking || media.error || silent(media) ||
              document.visibilityState !== 'visible' || location.pathname !== '/watch' ||
              id !== new URL(location.href).searchParams.get('v') ||
              player.matches('.ad-showing, .ad-interrupting') || !player.contains(media) ||
              (source && media.currentSrc !== source) || Math.abs(media.currentTime - start) > 0.1) return;
          stalledMedia = media;
          stalledTime = media.currentTime;
          for (const name of ['timeupdate', 'pause', 'ended', 'emptied'])
            document.addEventListener(name, clearStall, true);
          notify('stalled');
        }, 8000);
      };
      document.addEventListener('play', startPlayback, true);
      if (youtube) document.addEventListener('volumechange', startPlayback, true);
      window.addEventListener('pagehide', clear);
      window.addEventListener('yt-navigate-start', clear);
    }
    """#

    private init(started: @escaping (WKWebView) -> Void, stalled: @escaping (WKWebView, Bool) -> Void) {
        self.started = started
        self.stalled = stalled
    }

    static func observe(_ web: WKWebView, started: @escaping (WKWebView) -> Void,
                        stalled: @escaping (WKWebView, Bool) -> Void) {
        let content = web.configuration.userContentController
        content.add(WindowMediaStart(started: started, stalled: stalled), contentWorld: .defaultClient, name: name)
        content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                           forMainFrameOnly: false, in: .defaultClient))
    }

    static func observeCurrentDocument(in web: WKWebView) {
        // The replacement view may already have started loading before it received the user script.
        web.evaluateJavaScript(source, in: nil, in: .defaultClient, completionHandler: nil)
    }

    static func stopObserving(_ web: WKWebView) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: name, contentWorld: .defaultClient)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let web = message.webView, let event = message.body as? String else { return }
        if event == "start" { started(web) }
        if message.frameInfo.isMainFrame, event == "stalled" || event == "cleared",
           CarYouTubeSearchBridge.isYouTubePage(web.url) {
            stalled(web, event == "stalled")
        }
    }
}
