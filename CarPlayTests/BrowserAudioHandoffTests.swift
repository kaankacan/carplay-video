import AVFoundation
import UIKit
import WebKit
import XCTest
@testable import CarPlayVideo

final class BrowserAudioHandoffTests: XCTestCase {
    private enum Failure: Error { case busy, timeout(String) }

    @MainActor
    private func waitUntil(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(18))
        while !condition() {
            if ContinuousClock.now >= deadline { throw Failure.timeout(message) }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    @MainActor
    func testBrowserRetriesAudioOnlyForCurrentPlayback() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        var activations = 0
        var releases = 0
        let media = CarBrowserMedia(activate: {
            activations += 1
            if activations == 1 { throw Failure.busy }
        }, deactivate: { releases += 1 })
        let owner = NSObject()
        var results = [Bool]()
        media.takeAudio(owner: owner, isCurrent: { true }) { results.append($0) }
        try await waitUntil("Audio did not recover after a busy route") { !results.isEmpty }
        XCTAssertEqual(results, [true])
        XCTAssertEqual(activations, 2)
        media.releaseAudio()
        media.releaseAudio()
        XCTAssertEqual(releases, 1)
    }

    @MainActor
    func testColdYouTubeEntryReusesCleanObserverAndWarmEntriesReplaceIt() {
        var changes = 0
        let initial = CarBrowserMedia(activate: { changes += 1 }, deactivate: { changes += 1 })
        let first = initial.freshYouTubeSession()
        XCTAssertTrue(first === initial)
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        first.observe(web, navigationStarted: false, onPlayback: { _ in },
                      onYouTubeSearch: { _ in }, onFocus: { _, _, _ in })
        first.detach()
        let afterPage = first.freshYouTubeSession()
        XCTAssertFalse(afterPage === first)
        afterPage.didCloseChannel()
        XCTAssertFalse(afterPage.freshYouTubeSession() === afterPage)
        XCTAssertEqual(changes, 0, "No native audio activation or release before a play request.")
    }

    @MainActor
    func testInterruptedRetryDefersToWebKitUntilNextFreshEntry() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let defaults = UserDefaults.standard
        let key = PlaybackDiagnostics.key
        let saved = defaults.string(forKey: key)
        defaults.removeObject(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        let owner = NSObject()
        var starts = 0, stops = 0, successes = 0
        let initial = CarBrowserMedia(activate: { starts += 1 }, deactivate: { stops += 1 })
        initial.didCloseChannel()
        let entry = initial.freshYouTubeSession()
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        entry.observe(web, navigationStarted: false, onPlayback: { _ in },
                      onYouTubeSearch: { _ in }, onFocus: { _, _, _ in })
        func request(_ media: CarBrowserMedia) {
            media.takeAudio(owner: owner, isCurrent: { true }) { success in
                XCTAssertTrue(success)
                successes += 1
            }
        }
        request(entry)
        try await waitUntil("Initial request") { successes == 1 }
        XCTAssertEqual(starts, 1)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.began.rawValue)])
        let lost = NSLocalizedString(PlaybackDiagnostics.Event.audioLost.rawValue, comment: "")
        try await waitUntil("Interruption not observed") { defaults.string(forKey: key)?.contains(lost) == true }
        let retry = entry.freshYouTubeSession(recoveringPlayback: true)
        XCTAssertFalse(retry === entry)
        request(retry)
        try await waitUntil("Recovery request") { successes == 2 }
        retry.releaseAudio()
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 0, "A retry must not deactivate someone else's route.")
        let next = retry.freshYouTubeSession()
        request(next)
        try await waitUntil("Normal entry") { successes == 3 }
        XCTAssertEqual(starts, 2)
        next.releaseAudio()
        XCTAssertEqual(stops, 1)
    }

    @MainActor
    func testStalledVideoOffersRetryDuringFillAndHidesItOnProgress() throws {
        let tab = BrowserTab(isParkedCarTab: true, allowsElementFullscreen: true)
        defer { tab.retire() }
        var taps = 0
        let page = CarBrowserPageView(actions: .init(back: {}, home: {}, address: {}, favorite: {},
            search: {}, fillVideo: {}, changeMode: {}, retry: { taps += 1 }))
        page.frame = CGRect(x: 0, y: 0, width: 640, height: 240)
        let retry = try XCTUnwrap(page.arrangedSubviews.compactMap { $0 as? UIStackView }
            .flatMap { $0.arrangedSubviews }.compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "carWindow.retry" })
        let status = try XCTUnwrap(retry.superview)
        page.update(tab, favorite: false, stretched: true, error: nil)
        XCTAssertTrue(status.isHidden)
        page.update(tab, favorite: false, stretched: true, error: nil, playbackStalled: true)
        page.layoutIfNeeded()
        XCTAssertFalse(status.isHidden)
        XCTAssertGreaterThanOrEqual(retry.bounds.width, 44)
        XCTAssertGreaterThanOrEqual(retry.bounds.height, 44)
        XCTAssertEqual(taps, 0)
        retry.sendActions(for: .touchUpInside)
        XCTAssertEqual(taps, 1)
        page.update(tab, favorite: false, stretched: false, error: nil)
        XCTAssertTrue(status.isHidden)
    }

    @MainActor
    func testLeavingTheBrowserCancelsBusyRouteRetry() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        var attempts = 0
        let media = CarBrowserMedia(activate: {
            attempts += 1
            throw Failure.busy
        }, deactivate: { XCTFail("Never owned audio") })
        let owner = NSObject()
        media.takeAudio(owner: owner, isCurrent: { true }) { _ in XCTFail("Stale playback request") }
        try await waitUntil("No initial attempt") { attempts == 1 }
        media.detach()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(attempts, 1)
    }

    private func fixture() throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource: "fullscreen-long", withExtension: "mp4",
                                      subdirectory: "ParkedVideoFixture"))
    }

    @MainActor
    func testReturningToBrowserWaitsForVLCAndCancelsIfTabChanges() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let source = try fixture()
        let car = CarWindowBrowserController()
        car.view.frame = CGRect(x: 0, y: 0, width: 800, height: 350)
        car.view.layoutIfNeeded()
        defer { car.resetForInactivity() }
        func children(_ view: UIView) -> [UIView] {
            [view] + view.subviews.flatMap { children($0) }
        }
        func tap(_ id: String) throws {
            let button = try XCTUnwrap(children(car.view).compactMap { $0 as? UIButton }
                .first { $0.accessibilityIdentifier == id }, id)
            button.sendActions(for: .touchUpInside)
            car.view.layoutIfNeeded()
        }
        func retiringStream() throws -> Task<Void, Never> {
            let engine = StreamPlaybackEngine()
            XCTAssertTrue(engine.openVLC(source, audioOnly: true, fillsScreen: false))
            engine.stop()
            return try XCTUnwrap(StreamPlaybackEngine.retiringPlayer)
        }
        func waiting() -> Bool {
            children(car.view).contains { $0.accessibilityIdentifier == "carWindow.waitingForStream" }
        }
        func page() -> WKWebView? { children(car.view).compactMap { $0 as? WKWebView }.first }

        try tap("carWindow.parked")
        try tap("carWindow.address")
        for character in "localhost" { try tap("carWindow.key." + String(character)) }
        let first = try retiringStream()
        try tap("carWindow.keyboard.submit")
        XCTAssertTrue(waiting())
        XCTAssertNil(page())
        try tap("carWindow.tab.home")
        await first.value
        await Task.yield()
        XCTAssertFalse(waiting())
        XCTAssertNil(page())
        let second = try retiringStream()
        try tap("carWindow.tab.browser")
        XCTAssertTrue(waiting())
        XCTAssertNil(page())
        await second.value
        try await waitUntil("Did not resume the requested page") { page() != nil }
        page()?.stopLoading()
        XCTAssertNil(StreamPlaybackEngine.retiringPlayer)
        XCTAssertFalse(waiting())
    }

    @MainActor
    func testEmbeddedChannelRestoresPreviousRouteAfterRapidCancellation() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let audio = AVAudioSession.sharedInstance()
        let original = ChannelAudioConfiguration(audio)
        defer {
            try? audio.setActive(false)
            try? original.restore(on: audio)
        }
        // A different initial configuration makes a missing restore observable.
        try audio.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
        let prior = ChannelAudioConfiguration(audio)
        let channel = StreamPlaybackEngine(embeddedCarChannel: true)
        try channel.activateAudio(audioOnly: false)
        XCTAssertEqual(audio.routeSharingPolicy, .default)
        let url = try fixture()
        channel.openNative(url, audioOnly: false, isChannel: true) { XCTFail("Fixture failed") }
        channel.stop(releaseAudio: true)
        let shutdown = try XCTUnwrap(StreamPlaybackEngine.retiringPlayer)
        // A second channel is selected, then dismissed before its 150ms debounce.
        // It must not cancel the cleanup of the only channel that acquired audio.
        let next = StreamPlayerViewController(url: url, title: "Cancelled",
            channelID: "queued", embeddedCarChannel: true) {}
        next.loadViewIfNeeded()
        next.stop()
        XCTAssertFalse(next.activatedCarChannel)
        await shutdown.value
        XCTAssertNil(StreamPlaybackEngine.retiringPlayer)
        XCTAssertEqual(ChannelAudioConfiguration(audio), prior)
    }

    @MainActor
    func testRetiringNativeChannelCannotOverwriteNewOwner() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let audio = AVAudioSession.sharedInstance()
        let original = ChannelAudioConfiguration(audio)
        defer {
            try? audio.setActive(false)
            try? original.restore(on: audio)
        }
        try audio.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        let channel = StreamPlaybackEngine(embeddedCarChannel: true)
        try channel.activateAudio(audioOnly: false)
        channel.openNative(try fixture(), audioOnly: false, isChannel: true) { XCTFail("Fixture failed") }
        channel.stop(releaseAudio: true)
        let shutdown = try XCTUnwrap(StreamPlaybackEngine.retiringPlayer)
        NotificationCenter.default.post(name: CarVideoPlayer.phoneWillTakePlayback, object: NSObject())
        try audio.setCategory(.playback, mode: .default, policy: .longFormAudio)
        let latest = ChannelAudioConfiguration(audio)
        await shutdown.value
        XCTAssertEqual(ChannelAudioConfiguration(audio), latest)
        XCTAssertNil(StreamPlaybackEngine.retiringPlayer)
    }

    @MainActor
    func testWebKitHandoffDoesNotFightInterruptionsOrDeactivateAnotherSession() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        var starts = 0, stops = 0
        let media = CarBrowserMedia(activate: { starts += 1 }, deactivate: { stops += 1 })
        let owner = NSObject()
        var completed = 0
        func request() {
            media.takeAudio(owner: owner, isCurrent: { true }) { success in
                XCTAssertTrue(success)
                completed += 1
            }
        }
        request()
        try await waitUntil("Normal browser activation") { completed == 1 }
        XCTAssertEqual(starts, 1)
        media.releaseAudio()
        XCTAssertEqual(stops, 1)
        media.didCloseChannel()
        for clip in 1...6 {
            request()
            try await waitUntil("Post-channel request \(clip)") { completed == clip + 1 }
            NotificationCenter.default.post(name: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                userInfo: [AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.began.rawValue)])
            try await Task.sleep(for: .milliseconds(25))
            if clip == 3 { media.releaseAudio() }
        }
        media.resetChannelHandoff()
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(stops, 1)
        request()
        try await waitUntil("Fresh connection must retain the original activation") { completed == 8 }
        media.releaseAudio()
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(stops, 2)
    }

    private enum Entry: String { case direct, native, fallback, nativeToYouTube, fallbackToYouTube }

    @MainActor
    func testConsecutiveAudibleWebVideosWithoutChannel() async throws {
        try await checkConsecutiveWebVideos(.direct)
    }

    @MainActor
    func testNativeChannelToFreshAudibleWebVideoAdvances() async throws {
        try await checkConsecutiveWebVideos(.native)
    }

    @MainActor
    func testNativeFailureToVLCToConsecutiveWebVideos() async throws {
        try await checkConsecutiveWebVideos(.fallback)
    }

    @MainActor
    func testNativeChannelToFreshYouTubeSessionAdvances() async throws {
        try await checkConsecutiveWebVideos(.nativeToYouTube)
    }

    @MainActor
    func testVLCChannelToFreshYouTubeSessionAdvances() async throws {
        try await checkConsecutiveWebVideos(.fallbackToYouTube)
    }

    @MainActor
    private func checkConsecutiveWebVideos(_ entry: Entry) async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: dir) }
        // This owned H.264 clip has an AAC tone. The long fullscreen fixture has no audio track.
        let source = try XCTUnwrap(Bundle.main.url(forResource: "playback-demo", withExtension: "mp4"))
        let clips = 1...6
        for clip in clips {
            try files.copyItem(at: source, to: dir.appendingPathComponent("clip-\(clip).mp4"))
        }
        let page = dir.appendingPathComponent("new-page.html")
        try """
        <!doctype html><meta name="viewport" content="width=device-width">
        <video playsinline style="width:100%;height:200px"></video>
        <script>
        const v = document.querySelector('video');
        let current = 0;
        function playClip(id, duration) {
          current = id;
          document.title = 'loading-' + id;
          const file = new URL('clip-' + id + '.mp4', location.href).href;
          let first, last = -1, frames = 0;
          function frame(now, info) {
            if (current !== id) return;
            if (window.routeReady === id && v.currentSrc === file && !v.paused && !v.muted &&
                v.volume > 0 && !v.error && info.width > 0 && info.height > 0 && info.mediaTime > last) {
              if (!first) first = {media: info.mediaTime, time: v.currentTime};
              last = info.mediaTime;
              if (++frames >= 3 && last - first.media > duration && v.currentTime - first.time > duration) {
                document.title = 'advanced-' + id;
                return;
              }
            }
            v.requestVideoFrameCallback(frame);
          }
          v.pause();
          v.src = file;
          v.requestVideoFrameCallback(frame);
          v.play().catch(e => {
            if (current === id) document.title = 'play-failed-' + id + '-' + e.name;
          });
        }
        document.title = 'ready';
        </script>
        """.write(to: page, atomically: true, encoding: .utf8)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }

        let audio = AVAudioSession.sharedInstance()
        let before = ChannelAudioConfiguration(audio)
        defer { try? before.restore(on: audio) }
        let initialMedia = CarBrowserMedia()
        let defaults = UserDefaults.standard
        let key = PlaybackDiagnostics.key
        let saved = defaults.string(forKey: key)
        defaults.removeObject(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        if entry != .direct {
            let store = IPTVStore(directory: dir)
            var closed = false
            let stream = StreamPlayerViewController(url: source, title: "Native channel",
                channelID: "fixture-native", embeddedCarChannel: true, history: store) { closed = true }
            host.addChild(stream)
            host.view.addSubview(stream.view)
            stream.view.frame = host.view.bounds
            stream.didMove(toParent: host)
            window.layoutIfNeeded()
            defer {
                stream.stop()
                stream.willMove(toParent: nil)
                stream.view.removeFromSuperview()
                stream.removeFromParent()
            }
            let layer = try XCTUnwrap(stream.view.subviews.compactMap { $0.layer as? AVPlayerLayer }.first)
            if entry == .fallback || entry == .fallbackToYouTube {
                // Inject only AVPlayer failure. The switch to VLC, AAC decoding,
                // player retirement and subsequent browser playback are real.
                try await waitUntil("No native item before fallback") { layer.player?.currentItem != nil }
                let item = try XCTUnwrap(layer.player?.currentItem)
                NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: item)
                let output = NSLocalizedString(PlaybackDiagnostics.Event.vlcAudioOutput.rawValue, comment: "")
                try await waitUntil("VLC did not send decoded audio buffers to output") {
                    layer.player == nil && stream.isPlaybackActive &&
                        defaults.string(forKey: key)?.contains(output) == true
                }
            } else {
                try await waitUntil("Native channel did not display video with enabled audio") {
                    guard let player = layer.player, let item = player.currentItem else { return false }
                    return layer.isReadyForDisplay && player.timeControlStatus == .playing &&
                        player.currentTime().seconds > 0.65 && !player.isMuted && player.volume > 0 &&
                        item.tracks.contains { $0.assetTrack?.mediaType == .audio && $0.isEnabled } &&
                        stream.isPlaybackActive && store.recentIDs.first == "fixture-native"
                }
                XCTAssertEqual(layer.player?.allowsExternalPlayback, false)
            }
            let close = try XCTUnwrap(stream.view.subviews.compactMap { $0 as? UIButton }
                .first { $0.accessibilityIdentifier == "stream.close" })
            close.sendActions(for: .touchUpInside)
            XCTAssertTrue(closed)
            XCTAssertTrue(stream.activatedCarChannel)
            if stream.activatedCarChannel { initialMedia.didCloseChannel() }
            XCTAssertNotNil(StreamPlaybackEngine.retiringPlayer)
            XCTAssertNil(layer.player)
            XCTAssertFalse(stream.isPlaybackActive)
        }

        // Keep the scene and audio session alive. Only the video and its player change.
        await StreamPlaybackEngine.retiringPlayer?.value
        XCTAssertEqual(ChannelAudioConfiguration(AVAudioSession.sharedInstance()), before)
        let fresh = entry == .nativeToYouTube || entry == .fallbackToYouTube
        let media = fresh ? initialMedia.freshYouTubeSession() : initialMedia
        XCTAssertEqual(media !== initialMedia, fresh)
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = [] // Local test only.
        let web = WKWebView(frame: host.view.bounds, configuration: config)
        host.view.addSubview(web)
        var activated: Bool?
        media.observe(web, navigationStarted: false, onPlayback: { [weak media, weak web] view in
            guard view === web else { return }
            media?.takeAudio(owner: host, isCurrent: { [weak view] in view?.window != nil }) {
                activated = $0
            }
        }, onYouTubeSearch: { _ in }, onFocus: { _, _, _ in })
        defer {
            web.pauseAllMediaPlayback(completionHandler: nil)
            media.detach()
            media.releaseAudio()
            web.stopLoading()
        }
        web.loadFileURL(page, allowingReadAccessTo: dir)
        try await waitUntil("Local video page did not load") { web.title == "ready" }
        // Model consecutive watch links in one document. Keep the same web view, media
        // element and audio coordinator. A previous clip's frame must not pass the next check.
        let path = entry.rawValue
        for clip in clips {
            activated = nil
            let step = "Clip \(clip) \(path)"
            // Include a sustained run beyond the five-second interruption seen on device.
            let duration = clip == clips.upperBound ? 5.25 : 1.0
            _ = try await web.evaluateJavaScript("playClip(\(clip), \(duration)); true")
            try await waitUntil("\(step) did not request audio") {
                activated != nil || web.title?.hasPrefix("play-failed-") == true
            }
            guard activated == true else { return XCTFail("\(step) activation failed, \(web.title ?? "")") }
            _ = try await web.evaluateJavaScript("window.routeReady = \(clip)")
            let expected = "advanced-\(clip)"
            try await waitUntil("\(step) did not present new frames with audio enabled") {
                web.title == expected || web.title?.hasPrefix("play-failed-") == true
            }
            guard web.title == expected else { return XCTFail("\(step) failed, \(web.title ?? "")") }
        }
        let log = defaults.string(forKey: key) ?? ""
        func recorded(_ event: PlaybackDiagnostics.Event) -> Bool {
            log.contains(NSLocalizedString(event.rawValue, comment: ""))
        }
        XCTAssertEqual(recorded(.webPlayback), entry == .direct || fresh, path)
        XCTAssertEqual(recorded(.webManaged), entry != .direct && !fresh, path)
        XCTAssertEqual(recorded(.webAdvanced), entry != .direct, path)
        XCTAssertFalse(recorded(.webStationary), path)
        XCTAssertFalse(web.canGoBack)
    }

    @MainActor
    func testInterruptedVLCToWebKitVideoAdvancesWithoutReload() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: dir) }
        let alias = dir.appendingPathComponent("stream.mkv")
        let clip = dir.appendingPathComponent("sample.mp4")
        try files.copyItem(at: fixture(), to: alias)
        try files.copyItem(at: fixture(), to: clip)
        let html = dir.appendingPathComponent("index.html")
        try """
        <!doctype html><meta name="viewport" content="width=device-width">
        <video style="width:100%" playsinline muted autoplay loop src="sample.mp4"></video>
        <script>
        const v = document.querySelector('video');
        let frames = 0;
        function frame() {
          if (++frames >= 3 && v.currentTime > 0.2) document.title = 'frames-advanced';
          else v.requestVideoFrameCallback(frame);
        }
        v.requestVideoFrameCallback(frame);
        </script>
        """.write(to: html, atomically: true, encoding: .utf8)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        let stream = StreamPlayerViewController(url: alias, title: "Interrupted") {}
        host.addChild(stream)
        host.view.addSubview(stream.view)
        stream.view.frame = host.view.bounds
        stream.didMove(toParent: host)
        defer { stream.stop(); window.isHidden = true; window.rootViewController = nil }
        XCTAssertNotNil(stream.startupDeadline)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.began.rawValue)])
        try await waitUntil("Interrupted VLC startup is still active") { stream.startupDeadline == nil }
        stream.stop()
        stream.willMove(toParent: nil)
        stream.view.removeFromSuperview()
        stream.removeFromParent()

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // Test fixture only. Production still requires a real play gesture.
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: host.view.bounds, configuration: config)
        host.view.addSubview(web)
        let media = CarBrowserMedia()
        var activated = false
        media.observe(web, navigationStarted: false, onPlayback: { [weak media] view in
            media?.takeAudio(owner: host, isCurrent: { [weak view] in view?.window != nil }) {
                activated = $0
            }
        }, onYouTubeSearch: { _ in }, onFocus: { _, _, _ in })
        defer {
            web.pauseAllMediaPlayback(completionHandler: nil)
            media.detach()
            media.releaseAudio()
            web.stopLoading()
        }
        await StreamPlaybackEngine.retiringPlayer?.value
        web.loadFileURL(html, allowingReadAccessTo: dir)
        try await waitUntil("Local WebKit frames did not advance") { web.title == "frames-advanced" }
        try await waitUntil("WebKit did not reclaim audio") { activated }
        XCTAssertFalse(web.canGoBack)
    }
}
