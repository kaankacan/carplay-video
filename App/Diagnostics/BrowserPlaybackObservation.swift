#if DEBUG
import Foundation
import WebKit

/// Installs a read-only, main-document probe for the opt-in watch-page trial.
@MainActor
final class BrowserPlaybackObservation: NSObject, WKScriptMessageHandler {
    private static let messageName = "carPlayVideoVideoTrial"
    private static var rowsWritten = 0
    private static let file: FileHandle? = {
        do {
            let cache = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
            let folder = cache.appendingPathComponent("CarPlayVideoTrial", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appendingPathComponent("youtube-playback.ndjson")
            let start: [String: Any] = ["event": "start", "at": Date().timeIntervalSince1970]
            var first = try JSONSerialization.data(withJSONObject: start)
            first.append(10)
            try first.write(to: path, options: .atomic)
            let file = try FileHandle(forWritingTo: path)
            try file.seekToEnd()
            return file
        } catch {
            NSLog("CarPlayVideo watch trial: unable to initialize observations.")
            return nil
        }
    }()

    static func install(in configuration: WKWebViewConfiguration) {
        guard ProcessInfo.processInfo.arguments.contains("-observe-youtube-playback"), file != nil else { return }
        let world = WKContentWorld.defaultClient
        let controller = configuration.userContentController
        controller.add(BrowserPlaybackObservation(), contentWorld: world, name: messageName)
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: world))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard Self.rowsWritten < 1200, message.frameInfo.isMainFrame, message.name == Self.messageName,
              let file = Self.file, let body = message.body as? [String: Any],
              let event = body["event"] as? String, ["tap", "sample"].contains(event) else { return }
        var row: [String: Any] = ["event": event, "at": Date().timeIntervalSince1970]
        for name in ["watch", "targetTitle", "video", "paused", "ad", "trustedTap",
                     "time", "duration", "frames", "width", "height", "ready", "error", "network", "bufferedUntil"] {
            if let n = body[name] as? NSNumber, n.doubleValue.isFinite { row[name] = n }
        }
        for (key, allowed) in [("blocked", ["consent", "verification", "unavailable"]),
                               ("visibility", ["hidden", "visible"]),
                               ("target", ["playControl", "video", "watchPage"])] {
            if let value = body[key] as? String, allowed.contains(value) { row[key] = value }
        }
        do {
            var data = try JSONSerialization.data(withJSONObject: row)
            data.append(10)
            try file.write(contentsOf: data)
            Self.rowsWritten += 1
        } catch {
            NSLog("CarPlayVideo watch trial: unable to write an observation.")
        }
    }

    private static let script = """
    (() => {
      const handler = window.webkit.messageHandlers.carPlayVideoVideoTrial;
      const isWatch = () => ['m.youtube.com', 'www.youtube.com', 'youtube.com'].includes(location.hostname)
        && location.pathname === '/watch' && new URLSearchParams(location.search).get('v') === 'jNQXAC9IVRw';
      const isConsent = () => ['consent.youtube.com', 'consent.google.com'].includes(location.hostname);
      let trustedTap = false;
      let previousWatch = false;
      let blocked = null;
      let ticks = 0;
      function sample(event, target) {
        const watch = isWatch();
        if (!watch && previousWatch) trustedTap = false;
        previousWatch = watch;
        const row = { event, watch, trustedTap, visibility: document.visibilityState };
        if (target) row.target = target;
        if (isConsent()) row.blocked = 'consent';
        if (watch) {
          if (ticks++ % 4 === 0) {
            const text = (document.body?.innerText || '').slice(0, 6000);
            blocked = null;
            if (/before you continue|devam etmeden önce/i.test(text)) blocked = 'consent';
            if (/confirm you.re not a bot|verify you.re human|robot olmadığınızı|bot olmadığınızı/i.test(text)) blocked = 'verification';
            if (/video unavailable|video kullanılamıyor|bu video kullanılam/i.test(text)) blocked = 'unavailable';
          }
          if (blocked) row.blocked = blocked;
          row.targetTitle = /me at the zoo/i.test(document.title);
          row.ad = !!document.querySelector('.ad-showing');
          const video = document.querySelector('video');
          row.video = !!video;
          if (video) {
            const q = video.getVideoPlaybackQuality?.();
            Object.assign(row, {
              paused: video.paused, time: video.currentTime, width: video.videoWidth, height: video.videoHeight,
              ready: video.readyState, error: video.error?.code ?? 0, network: video.networkState,
              bufferedUntil: video.buffered.length ? video.buffered.end(video.buffered.length - 1) : 0
            });
            if (Number.isFinite(video.duration)) row.duration = video.duration;
            const frames = q ? q.totalVideoFrames - q.droppedVideoFrames : video.webkitDecodedFrameCount;
            if (Number.isFinite(frames)) row.frames = frames;
          }
        }
        handler.postMessage(row);
      }
      function tapped(event) {
        if (!event.isTrusted || !isWatch() || trustedTap) return;
        const path = event.composedPath();
        const play = path.some(el => el.matches?.('button,[role="button"]') &&
          (/^(play|play video|oynat|videoyu oynat)( \\(k\\))?$/i.test(el.getAttribute('aria-label') || '')
           || el.matches('.ytp-large-play-button,.ytp-play-button')));
        const target = play ? 'playControl' : path.some(el => el.tagName === 'VIDEO') ? 'video' : 'watchPage';
        trustedTap = true;
        sample('tap', target);
      }
      window.addEventListener('pointerup', tapped, { capture: true, passive: true });
      window.addEventListener('click', tapped, { capture: true, passive: true });
      sample('sample');
      // One synchronous, non-overlapping read per tick. Only finite media counters leave the page.
      setInterval(() => sample('sample'), 500);
    })()
    """
}
#endif
