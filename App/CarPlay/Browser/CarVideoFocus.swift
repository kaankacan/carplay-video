import Foundation
import WebKit

/// A user-requested CSS presentation of the existing video, including iframe players.
/// It never changes the media element, its source, its playback time, or its playback state.
@MainActor
final class CarVideoFocus: NSObject, WKScriptMessageHandler {
    private struct Candidate {
        let frame: WKFrameInfo
        let identifier: String
        let playing: Bool
        let area: Double
    }

    private enum Phase: Equatable { case idle, probing, focusing, active }
    private static let handlerName = "carPlayVideoCarVideoFocus"
    private weak var web: WKWebView?
    private let onChange: (Bool, String?) -> Void
    private let token = UUID().uuidString
    private var phase: Phase = .idle
    private var request: String?
    private var candidates: [Candidate] = []
    private var deadline: Task<Void, Never>?
    private var detached = false
    private var originalPageZoom: CGFloat?
    private var mainFrameOnly = false

    init(web: WKWebView, onChange: @escaping (Bool, String?) -> Void) {
        self.web = web
        self.onChange = onChange
        super.init()
        let content = web.configuration.userContentController
        content.add(self, contentWorld: .defaultClient, name: Self.handlerName)
        content.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart,
                                           forMainFrameOnly: false, in: .defaultClient))
    }

    /// Useful when the replacement WKWebView's main document began loading before attachment.
    func observeCurrentDocument() {
        guard !detached else { return }
        web?.evaluateJavaScript(source, in: nil, in: .defaultClient, completionHandler: nil)
    }

    func stretch(mainFrameOnly: Bool = false) {
        guard !detached, let web, phase == .idle else { return }
        guard web.fullscreenState == .notInFullscreen else {
            onChange(false, String(localized: "Önce oynatıcının tam ekranından çıkıp Ekranı doldur düğmesine dokunun."))
            return
        }
        self.mainFrameOnly = mainFrameOnly
        let identifier = UUID().uuidString
        request = identifier
        phase = .probing
        candidates.removeAll()
        let script = source + "\nwindow.__carPlayVideoCarVideoFocus.probe('\(identifier)', innerWidth * innerHeight);"
        // Install idempotently in the current main document before asking its existing frames.
        web.evaluateJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.request == identifier, self.phase == .probing else { return }
            guard case .success(let value) = result else {
                self.fail(String(localized: "Sayfa yanıt vermedi. Videoyu başlatıp yeniden deneyin."))
                return
            }
            if value as? String == "youtube-focused" {
                self.finishFocus()
                return
            }
            self.deadline?.cancel()
            self.deadline = Task { @MainActor [weak self] in
                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                catch { return }
                self?.focusCandidate(for: identifier)
            }
        }
        // A WebKit process that does not complete evaluation must not leave the native UI waiting.
        deadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 5_000_000_000) }
            catch { return }
            guard let self, self.request == identifier, self.phase == .probing else { return }
            self.fail(String(localized: "Sayfa yanıt vermedi. Yeniden deneyin."))
        }
    }

    func restore() {
        guard let previous = request else { return }
        deadline?.cancel()
        deadline = nil
        phase = .idle
        request = nil
        candidates.removeAll()
        restorePageZoom()
        restoreFrames(previous)
        onChange(false, nil)
    }

    func detach() {
        guard !detached else { return }
        restore()
        detached = true
        web?.evaluateJavaScript("window.__carPlayVideoCarVideoFocus?.disposeAll();",
                                in: nil, in: .defaultClient, completionHandler: nil)
        web?.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName,
                                                                            contentWorld: .defaultClient)
        web = nil
    }

    private func restoreFrames(_ identifier: String?) {
        let value = identifier.map { "'\($0)'" } ?? "null"
        web?.evaluateJavaScript("window.__carPlayVideoCarVideoFocus?.restoreAll(\(value));",
                                in: nil, in: .defaultClient, completionHandler: nil)
    }

    private func restorePageZoom() {
        if let zoom = originalPageZoom { web?.pageZoom = zoom }
        originalPageZoom = nil
    }

    private func fail(_ message: String) {
        let previous = request
        deadline?.cancel()
        deadline = nil
        phase = .idle
        request = nil
        candidates.removeAll()
        restorePageZoom()
        restoreFrames(previous)
        onChange(false, message)
    }

    private func focusCandidate(for identifier: String) {
        guard request == identifier, phase == .probing, let web else { return }
        deadline?.cancel()
        guard let target = candidates.filter({ !mainFrameOnly || $0.frame.isMainFrame }).max(by: { left, right in
            left.playing == right.playing ? left.area < right.area : !left.playing
        }) else {
            fail(String(localized: "Bu sayfada görünür bir video bulunamadı. Videoyu başlatıp yeniden deneyin."))
            return
        }
        phase = .focusing
        deadline = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 3_000_000_000) }
            catch { return }
            guard let self, self.request == identifier, self.phase == .focusing else { return }
            self.fail(String(localized: "Video genişletilemedi. Sayfa görünümü geri yüklendi."))
        }
        let script = "window.__carPlayVideoCarVideoFocus?.focus('\(identifier)', '\(target.identifier)');"
        web.evaluateJavaScript(script, in: target.frame, in: .defaultClient) { [weak self] result in
            guard let self, self.request == identifier, self.phase == .focusing else { return }
            guard case .success(let value) = result, (value as? Bool) == true else {
                self.fail(String(localized: "Video genişletilemedi. Sayfa görünümü geri yüklendi."))
                return
            }
            // The main frame acknowledges only after every embedding iframe was expanded.
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !detached, message.name == Self.handlerName, message.webView === web,
              let body = message.body as? [String: Any], body["token"] as? String == token,
              let event = body["event"] as? String else { return }
        if event == "fullscreenIntent" || event == "autoIntent" {
            guard message.frameInfo.isMainFrame, phase == .idle,
                  Self.isYouTube(message.frameInfo.request.url), Self.isYouTube(web?.url) else { return }
            if event == "autoIntent", !CarBrowserPreferences.automaticallyFocusesVideo { return }
            stretch(mainFrameOnly: true)
            return
        }
        guard let identifier = body["request"] as? String, identifier == request else { return }
        switch event {
        case "candidate":
            guard phase == .probing, let area = (body["area"] as? NSNumber)?.doubleValue,
                  area.isFinite, area >= 1024, area <= 100_000_000,
                  let video = body["video"] as? String,
                  video.range(of: #"^v[0-9]{1,9}$"#, options: .regularExpression) != nil,
                  let playing = body["playing"] as? Bool else { return }
            candidates.append(Candidate(frame: message.frameInfo, identifier: video, playing: playing, area: area))
        case "focused":
            guard phase == .focusing, message.frameInfo.isMainFrame else { return }
            finishFocus()
        case "released":
            guard phase == .active || phase == .focusing else { return }
            restore()
        case "failed":
            guard phase == .focusing else { return }
            fail(String(localized: "Video genişletilemedi. Sayfa görünümü geri yüklendi."))
        default:
            break
        }
    }

    private func finishFocus() {
        deadline?.cancel()
        deadline = nil
        phase = .active
        candidates.removeAll()
        // Expand while the selected video is still visible at the browsing
        // scale. Changing zoom before focus can move a low-down video offscreen.
        originalPageZoom = web?.pageZoom
        web?.pageZoom = 1
        onChange(true, nil)
    }

    private var source: String {
        let label = String(localized: "Oynat")
        func quoted(_ value: String) -> String {
            (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        }
        return Self.script.replacingOccurrences(of: "__CARPLAYVIDEO_TOKEN__", with: token)
            .replacingOccurrences(of: "__CARPLAYVIDEO_PLAY__", with: quoted(label))
            .replacingOccurrences(of: "__CARPLAYVIDEO_FIXTURE__", with: quoted(Self.fixtureURL))
    }

    private static var fixtureURL: String {
#if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-test-window-browser"), arguments.contains("-test-bundled-web-video") {
            return Bundle.main.url(forResource: "youtube-controls", withExtension: "html",
                                   subdirectory: "ParkedVideoFixture")?.absoluteString ?? ""
        }
#endif
        return ""
    }

    private static func isYouTube(_ url: URL?) -> Bool {
        if let url, !fixtureURL.isEmpty, url.absoluteString == fixtureURL { return true }
        guard let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased() else { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    private static let script = #"""
    (() => {
      const token = '__CARPLAYVIDEO_TOKEN__';
      const key = '__carPlayVideoCarVideoFocus';
      if (window[key]?.token === token) return;
      window[key]?.disposeAll();
      let request = null;
      let candidate = null;
      let focused = null;
      let sequence = 0;
      let scroll = null;
      let observer = null;
      let repairTimer = null;
      let linkTimer = null;
      let retryTimer = null;
      let retryButton = null;
      let retryRevision = 0;
      let disposed = false;
      const saved = new Map();
      const enforced = new Map();
      const channel = 'carPlayVideoCarVideoFocus';
      const youtube = window === window.top && (/^https?:$/.test(location.protocol) && /(^|\.)youtube\.com$/i.test(location.hostname) || location.href === __CARPLAYVIDEO_FIXTURE__);
      let autoTimer = null;
      let gestureAt = -Infinity;
      let gestureVideo = null;
      let automaticVideo = null;

      function native(event, details = {}) {
        if (disposed || !request) return;
        try { window.webkit.messageHandlers.carPlayVideoCarVideoFocus.postMessage({token, request, event, ...details}); }
        catch (_) {}
      }
      function frames() { return [...document.querySelectorAll('iframe')]; }
      function send(target, kind, id, details = {}) {
        try { target?.postMessage({channel, token, kind, request: id, ...details}, '*'); }
        catch (_) {}
      }
      function visibleArea(element) {
        if (!element?.isConnected || document.visibilityState !== 'visible') return 0;
        const box = element.getBoundingClientRect();
        let left = Math.max(0, box.left), top = Math.max(0, box.top);
        let right = Math.min(innerWidth, box.right), bottom = Math.min(innerHeight, box.bottom);
        for (let parent = element; parent; parent = parent.parentElement) {
          const css = getComputedStyle(parent);
          if (css.display === 'none' || css.visibility !== 'visible' || Number(css.opacity) === 0) return 0;
          if (parent !== element) {
            const bounds = parent.getBoundingClientRect();
            if (/hidden|clip|scroll|auto/.test(css.overflowX)) {
              left = Math.max(left, bounds.left); right = Math.min(right, bounds.right);
            }
            if (/hidden|clip|scroll|auto/.test(css.overflowY)) {
              top = Math.max(top, bounds.top); bottom = Math.min(bottom, bounds.bottom);
            }
          }
        }
        return Math.max(0, right - left) * Math.max(0, bottom - top);
      }
      // A projected WebKit document can report hidden while its player is advancing.
      // For an explicit YouTube action, identify the media by its player and playback state.
      function watchVideo() {
        if (!youtube) return null;
        const videos = [...document.querySelectorAll('#movie_player video, #player video, video.html5-main-video')];
        return videos.find(video => video.isConnected && !video.paused && !video.ended &&
          video.videoWidth > 0 && !video.closest('ytd-video-preview, ytd-moving-thumbnail-renderer')) ?? null;
      }
      function videoArea(video) {
        const area = visibleArea(video);
        if (area >= 1024 || video !== watchVideo()) return area;
        return video.videoWidth * video.videoHeight;
      }
      function remember(element) {
        if (!saved.has(element)) saved.set(element, element.getAttribute('style'));
      }
      function style(element, properties) {
        remember(element);
        const desired = {...enforced.get(element)};
        for (const [name, value] of Object.entries(properties)) {
          if (element.style.getPropertyValue(name) !== value || element.style.getPropertyPriority(name) !== 'important') {
            element.style.setProperty(name, value, 'important');
          }
          // CSSOM canonicalizes e.g. top:0 to 0px. Store the serialized value,
          // otherwise the observer would continually reapply its own styles.
          desired[name] = element.style.getPropertyValue(name);
        }
        enforced.set(element, desired);
      }
      function restoreLocal(id) {
        if (id !== null && id !== request) return;
        observer?.disconnect(); observer = null;
        clearTimeout(repairTimer); repairTimer = null;
        for (const [element, old] of saved) {
          if (old === null) {
            // WebKit may keep CSSOM writes lazy: removing an unsynchronized style only
            // clears its declarations, leaving a later read to create style="".
            // Materialize the pending attribute first so removal restores true absence.
            element.getAttribute('style');
            element.removeAttribute('style');
          } else {
            element.setAttribute('style', old);
          }
        }
        saved.clear(); enforced.clear(); focused = null; candidate = null;
        if (scroll) { window.scrollTo(scroll.x, scroll.y); scroll = null; }
        request = null;
      }
      function restoreAll(id) {
        for (const frame of frames()) send(frame.contentWindow, 'restore', id);
        restoreLocal(id);
      }
      function release() {
        if (!focused || !request) return;
        const id = request;
        if (window === window.top) native('released'); else send(window.parent, 'released', id);
        restoreAll(id);
      }
      function expand(element) {
        if (!element?.isConnected) return false;
        if (!scroll) scroll = {x: window.scrollX, y: window.scrollY};
        let branch = element;
        const full = {
          position: 'fixed', top: '0', right: '0', bottom: '0', left: '0', width: '100vw', height: '100vh',
          'min-width': '0', 'min-height': '0', 'max-width': 'none', 'max-height': 'none', margin: '0',
          padding: '0', border: '0', 'box-sizing': 'border-box', display: 'block', visibility: 'visible',
          opacity: '1', transform: 'none', perspective: 'none', filter: 'none', contain: 'none',
          'clip-path': 'none', clip: 'auto', overflow: 'hidden', 'z-index': '2147483647',
          'pointer-events': 'auto', transition: 'none', animation: 'none',
          'aspect-ratio': 'auto', zoom: '1', 'content-visibility': 'visible'
        };
        while (branch) {
          style(branch, full);
          const parent = branch.parentElement;
          if (parent) for (const sibling of parent.children) {
            if (sibling !== branch && sibling instanceof HTMLElement) {
              style(sibling, {visibility: 'hidden', 'pointer-events': 'none'});
            }
          }
          branch = parent;
        }
        if (element instanceof HTMLVideoElement) {
          style(element, {'object-fit': 'fill', 'object-position': 'center', 'aspect-ratio': 'auto'});
        }
        focused = element;
        // Responsive players (including YouTube) rewrite inline width/height while playing.
        // Reassert only our active presentation styles, and only when a value changed.
        // Ignore unrelated page mutations and never fight a site's own observer
        // in an unbounded microtask loop. Coalesce writes instead of updating for every mutation.
        observer = new MutationObserver(records => {
          if (!focused?.isConnected) { release(); return; }
          for (const record of records) {
            const properties = enforced.get(record.target);
            if (!properties || record.type !== 'attributes') continue;
            for (const [name, value] of Object.entries(properties)) {
              const css = record.target.style;
              if (css.getPropertyValue(name) === value && css.getPropertyPriority(name) === 'important') continue;
              if (repairTimer === null) repairTimer = setTimeout(() => {
                repairTimer = null;
                if (!focused?.isConnected) { release(); return; }
                for (const [node, values] of enforced) if (node.isConnected) style(node, values);
              }, 32);
              return;
            }
          }
        });
        for (const node of enforced.keys()) {
          observer.observe(node, {childList: true, attributes: true, attributeFilter: ['style']});
        }
        return true;
      }
      function probe(id, cap) {
        if (disposed || typeof id !== 'string' || !Number.isFinite(cap) || cap < 1024) return false;
        clearRetry();
        if (request !== id) restoreLocal(null);
        request = id;
        // Capture before the native controller temporarily changes pageZoom.
        scroll = {x: window.scrollX, y: window.scrollY};
        candidate = null;
        const active = watchVideo();
        if (active && !active.webkitDisplayingFullscreen && expand(active)) return 'youtube-focused';
        for (const video of document.querySelectorAll('video')) {
          const area = Math.min(cap, videoArea(video));
          if (area < 1024) continue;
          const playing = !video.paused && !video.ended;
          if (!candidate || (playing && !candidate.playing) ||
              (playing === candidate.playing && area > candidate.area)) {
            candidate = {element: video, area, playing, identifier: 'v' + (++sequence)};
          }
        }
        if (candidate) native('candidate', {video: candidate.identifier, area: candidate.area, playing: candidate.playing});
        for (const frame of frames()) {
          const area = Math.min(cap, visibleArea(frame));
          if (area >= 1024) send(frame.contentWindow, 'probe', id, {cap: area});
        }
        return true;
      }
      function notifyExpanded() {
        if (window === window.top) native('focused'); else send(window.parent, 'expanded', request);
      }
      function focus(id, identifier) {
        if (disposed || id !== request || candidate?.identifier !== identifier ||
            videoArea(candidate.element) < 1024 || !expand(candidate.element)) return false;
        notifyExpanded();
        return true;
      }
      function receive(event) {
        const data = event.data;
        if (disposed || !data || data.channel !== channel || data.token !== token) return;
        if (event.source === window.parent && window !== window.top) {
          if (data.kind === 'probe') probe(data.request, data.cap);
          else if (data.kind === 'restore') restoreAll(data.request);
          else if (data.kind === 'dispose') disposeAll();
          return;
        }
        const frame = frames().find(item => item.contentWindow === event.source);
        if (!frame || data.request !== request) return;
        if (data.kind === 'expanded' && !focused) {
          if (visibleArea(frame) < 1024 || !expand(frame)) { native('failed'); return; }
          notifyExpanded();
        } else if (data.kind === 'released' && focused === frame) {
          release();
        }
      }
      function disposeAll() {
        for (const frame of frames()) send(frame.contentWindow, 'dispose', null);
        restoreLocal(null);
        disposed = true;
        window.removeEventListener('message', receive);
        window.removeEventListener('click', clicked, true);
        document.removeEventListener('playing', playing, true);
        document.removeEventListener('pause', paused, true);
        clearTimeout(linkTimer);
        clearTimeout(autoTimer);
        clearRetry();
        window.removeEventListener('pagehide', navigate);
        window.removeEventListener('yt-navigate-start', navigate);
        if (window[key]?.token === token) delete window[key];
      }
      function intent(event) {
        if (disposed || request || !youtube) return;
        try { window.webkit.messageHandlers.carPlayVideoCarVideoFocus.postMessage({token, event}); } catch (_) {}
      }
      function isAd(video) {
        const player = video?.closest('#movie_player, #player, .html5-video-player');
        return !!player?.matches('.ad-showing, .ad-interrupting') ||
          [...(player?.querySelectorAll('.ytp-ad-player-overlay, .ytp-ad-skip-button-container, .ytp-ad-preview-container') ?? [])]
            .some(marker => visibleArea(marker) > 0);
      }
      function clearRetry() {
        retryRevision++;
        document.removeEventListener('DOMContentLoaded', initialWatch);
        clearTimeout(retryTimer);
        retryButton?.remove();
        retryButton = null;
      }
      function navigate(event) {
        clearRetry();
        if (event.type === 'pagehide') clearTimeout(linkTimer);
        clearTimeout(autoTimer);
        if (focused) release();
      }
      function watchID() {
        return location.pathname === '/watch' ? new URL(location.href).searchParams.get('v') : null;
      }
      function mainVideo() {
        return document.querySelector('#movie_player video.html5-main-video, #movie_player video');
      }
      function paused(event) {
        if (event.isTrusted && event.target === mainVideo()) clearRetry();
      }
      // Returning from IPTV recreates the document from its URL, without a
      // watch-link click. Offer a gesture only for a player that never started.
      function initialWatch() {
        const id = watchID();
        if (id && !disposed) offerPlay(id);
      }
      function canOffer(video) {
        return video?.isConnected && video.paused && !video.ended && !video.error &&
          !video.played?.length && !isAd(video) &&
          !video.closest('ytd-video-preview, ytd-moving-thumbnail-renderer');
      }
      function offerPlay(id, delay = 2400) {
        clearRetry();
        const revision = retryRevision;
        let attempts = 0;
        function check() {
          if (revision !== retryRevision || disposed || request || !id || watchID() !== id || watchVideo()) return;
          const video = mainVideo();
          // The player can mount after the rest of a restored page.
          if (!video?.isConnected || !document.body) {
            if (++attempts < 5) retryTimer = setTimeout(check, 1000);
            return;
          }
          if (!canOffer(video)) return;
          const button = document.createElement('button');
          button.type = 'button';
          button.textContent = '▶  ' + __CARPLAYVIDEO_PLAY__;
          button.style.cssText = 'position:fixed;bottom:14px;left:50%;transform:translateX(-50%);z-index:2147483647;border:0;border-radius:32px;background:#35e399;color:#081410;padding:13px 26px;font:bold 22px system-ui';
          button.addEventListener('click', event => {
            if (!event.isTrusted || retryButton !== button) return;
            if (disposed || request || !button.isConnected || watchID() !== id ||
                mainVideo() !== video || !canOffer(video) || watchVideo()) { clearRetry(); return; }
            gestureAt = performance.now(); gestureVideo = video;
            clearRetry();
            const action = retryRevision;
            video.play().catch(() => {
              // A rejected gesture may offer another tap. Never call play() from a timer.
              if (action === retryRevision && watchID() === id && mainVideo() === video && canOffer(video))
                offerPlay(id, 600);
            });
          });
          retryButton = button;
          document.body.appendChild(button);
          retryTimer = setTimeout(clearRetry, 12000);
        }
        retryTimer = setTimeout(check, delay);
      }
      function clicked(event) {
        if (!event.isTrusted || !youtube || disposed) return;
        const target = event.target instanceof Element ? event.target : event.target?.parentElement;
        if (!target) return;
        const fullscreen = target.closest('.ytp-fullscreen-button, .fullscreen-icon, button[aria-label="Full screen"], button[aria-label="Tam ekran"]');
        if (fullscreen && !request &&
            !document.fullscreenElement && !document.webkitFullscreenElement) {
          const video = watchVideo() ?? [...document.querySelectorAll('video')].find(item => videoArea(item) >= 1024);
          if (video && !video.webkitDisplayingFullscreen) {
            event.preventDefault(); event.stopImmediatePropagation();
            intent('fullscreenIntent');
            return;
          }
        }
        if (request) return;
        const link = target.closest('a[href]');
        let watchLink = false;
        if (link) {
          try { const u = new URL(link.href); watchLink = /(^|\.)youtube\.com$/i.test(u.hostname) && u.pathname === '/watch' && u.searchParams.has('v'); } catch (_) {}
        }
        const player = target.closest('#movie_player, #player, .html5-video-player');
        const video = target instanceof HTMLVideoElement ? target : player?.querySelector('video');
        const playControl = target.closest('.ytp-play-button, .ytp-large-play-button, .player-controls-play-pause-icon, button[aria-label="Play"], button[aria-label="Oynat"]');
        if (watchLink || (video && (target === video || playControl) && !isAd(video))) {
          if (watchLink) {
            const selectedID = new URL(link.href).searchParams.get('v');
            // A user gesture may expire during YouTube's async in-page navigation.
            // Offer another real tap only for the selected video, never autoplay.
            clearTimeout(linkTimer);
            linkTimer = setTimeout(() => { if (!disposed) offerPlay(selectedID); }, 0);
          }
          gestureAt = performance.now(); gestureVideo = watchLink ? null : video;
          automaticVideo = null;
          clearTimeout(autoTimer);
        }
      }
      function playing(event) {
        const video = event.target;
        if (event.isTrusted && video === watchVideo()) clearRetry();
        // Native code reads the current preference for every intent, so changing
        // the setting does not leave an old value embedded in this document.
        if (!youtube || !event.isTrusted || !(video instanceof HTMLVideoElement) ||
            request || video === automaticVideo || performance.now() - gestureAt > 8000 ||
            (gestureVideo && gestureVideo !== video) || isAd(video) || videoArea(video) < 4096) return;
        const startedAt = video.currentTime;
        const source = video.currentSrc;
        clearTimeout(autoTimer);
        autoTimer = setTimeout(() => {
          let advanced = video.currentTime - startedAt;
          if (advanced < 0 && video.loop && Number.isFinite(video.duration)) advanced += video.duration;
          if (disposed || request || video.paused || video.ended || isAd(video) ||
              video.currentSrc !== source || advanced < 0.5 || videoArea(video) < 4096) return;
          automaticVideo = video; gestureAt = -Infinity;
          intent('autoIntent');
        }, 1800);
      }
      window.addEventListener('message', receive);
      window.addEventListener('pagehide', navigate);
      if (youtube) {
        window.addEventListener('yt-navigate-start', navigate);
        document.addEventListener('pause', paused, true);
        if (watchID()) {
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', initialWatch, {once: true});
          else initialWatch();
        }
      }
      window.addEventListener('click', clicked, true);
      document.addEventListener('playing', playing, true);
      window[key] = {token, probe, focus, restoreAll, disposeAll};
    })();
    """#
}
