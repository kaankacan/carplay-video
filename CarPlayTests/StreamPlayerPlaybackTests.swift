import AVFoundation
import UIKit
import VLCKit
import XCTest
@testable import CarPlayVideo

final class StreamPlayerPlaybackTests: XCTestCase {
    @MainActor
    private final class VLCPlayerObservation {
        var isActive = true
        var player: VLCMediaPlayer?
    }

    private enum PlaybackTestError: Error {
        case timedOut(String)
    }

    @MainActor
    private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor
    private func button(_ id: String, in controller: UIViewController) throws -> UIButton {
        try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == id }, id)
    }

    @MainActor
    private func tap(_ id: String, in controller: UIViewController) throws {
        let control = try button(id, in: controller)
        XCTAssertTrue(control.isEnabled, id + " is disabled")
        control.sendActions(for: .touchUpInside)
        controller.view.layoutIfNeeded()
    }

    @MainActor
    private func eventually(_ description: String, timeout: Duration = .seconds(15),
                            condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard condition() else { throw PlaybackTestError.timedOut(description) }
    }

    private func fixture() throws -> URL {
        try XCTUnwrap(Bundle.main.url(forResource: "fullscreen-long", withExtension: "mp4",
                                      subdirectory: "ParkedVideoFixture"),
                      "The owned 120-second fixture must be generated before building the simulator app.")
    }

    @MainActor
    private func mount(_ controller: UIViewController) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        host.view.backgroundColor = .black
        host.addChild(controller)
        host.view.addSubview(controller.view)
        controller.view.frame = host.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.didMove(toParent: host)
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        return window
    }

    @MainActor
    func testRapidChannelChangesOnlyStartTheFinalStream() async throws {
        let source = try fixture()
        var closed: [Int] = []
        let channels = (0..<8).map { index in
            StreamPlayerViewController(url: source, title: "Channel \(index)", channelID: "fixture-\(index)") {
                closed.append(index)
            }
        }
        defer { channels.forEach { $0.stop() } }

        // A rapid sequence of selections can finish before any decoder is ready.
        // Keep the old views alive to catch delayed callbacks that reopen a channel.
        for controller in channels { controller.loadViewIfNeeded() }
        let layers = try channels.map { controller in
            try XCTUnwrap(descendants(controller.view).compactMap { $0.layer as? AVPlayerLayer }.first)
        }
        XCTAssertEqual(closed, Array(0..<7))
        XCTAssertTrue(layers.allSatisfy { $0.player == nil })
        let last = try XCTUnwrap(layers.last)
        try await eventually("The final channel never opened") { last.player?.currentItem != nil }
        XCTAssertTrue(layers.dropLast().allSatisfy { $0.player == nil })
        let player = try XCTUnwrap(last.player)
        let item = try XCTUnwrap(player.currentItem)
        XCTAssertEqual(item.preferredForwardBufferDuration, 6)

        // A delayed AVPlayer failure must not launch VLC over the incoming browser.
        let center = NotificationCenter.default
        center.post(name: .AVPlayerItemFailedToPlayToEndTime, object: item)
        center.post(name: CarVideoPlayer.phoneWillTakePlayback, object: nil)
        center.post(name: CarVideoPlayer.willTakePlayback, object: nil)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(closed, Array(0..<8))
        XCTAssertNil(last.player)
        XCTAssertNil(player.currentItem)
        XCTAssertNil(StreamPlaybackEngine.retiringPlayer)
        XCTAssertFalse(channels.contains { $0.isPlaybackActive })
    }

    @MainActor
    func testAudioReleaseIsCancelledByNewOwner() {
        let center = NotificationCenter()
        var deactivations = 0
        for name in [CarVideoPlayer.phoneWillTakePlayback, CarVideoPlayer.willTakePlayback, ScreenCastSession.willStart] {
            let release = StreamAudioRelease(center: center)
            center.post(name: name, object: NSObject())
            release.finish { deactivations += 1 }
            XCTAssertEqual(deactivations, 0, "Late VLC shutdown would have muted the next owner.")
        }

        let unclaimed = StreamAudioRelease(center: center)
        unclaimed.finish { deactivations += 1 }
        unclaimed.finish { deactivations += 1 }
        XCTAssertEqual(deactivations, 1)
    }

    @MainActor
    func testVLCStartupRejectsRepeatedPlayAndCancelsOnInterruption() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let alias = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mkv")
        try FileManager.default.copyItem(at: fixture(), to: alias)
        defer { try? FileManager.default.removeItem(at: alias) }

        var closeCount = 0
        let controller = StreamPlayerViewController(url: alias, title: "Connecting") { closeCount += 1 }
        let window = try mount(controller)
        defer { controller.stop(); window.isHidden = true; window.rootViewController = nil }
        let play = try button("stream.playPause", in: controller)
        let deadline = try XCTUnwrap(controller.startupDeadline)
        XCTAssertFalse(play.isEnabled)
        // Simulate queued touch events in the same main-actor turn as open().
        for _ in 0..<12 { play.sendActions(for: .touchUpInside) }
        XCTAssertEqual(controller.startupDeadline, deadline)
        XCTAssertFalse(play.isEnabled)

        let center = NotificationCenter.default
        center.post(name: AVAudioSession.interruptionNotification, object: nil,
                    userInfo: [AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.began.rawValue)])
        try await eventually("Interruption left the connection in an unbounded loading state", timeout: .seconds(3)) {
            play.isEnabled && play.accessibilityLabel == String(localized: "Yeniden dene")
        }
        XCTAssertNil(controller.startupDeadline)
        XCTAssertFalse(controller.isPlaybackActive)
        XCTAssertEqual(closeCount, 0)
        center.post(name: CarVideoPlayer.phoneWillTakePlayback, object: nil)
        center.post(name: CarVideoPlayer.willTakePlayback, object: nil)
        await StreamPlaybackEngine.retiringPlayer?.value
        XCTAssertEqual(closeCount, 1)
        XCTAssertNil(controller.startupDeadline)
        XCTAssertFalse(controller.isPlaybackActive)
    }

    @MainActor
    func testImmediateVLCToNativeHandoffAndRepeatedClose() async throws {
        let source = try fixture()
        let alias = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mkv")
        try FileManager.default.copyItem(at: source, to: alias)
        defer { try? FileManager.default.removeItem(at: alias) }
        await StreamPlaybackEngine.retiringPlayer?.value
        var closeCount = 0
        let old = StreamPlayerViewController(url: alias, title: "VLC fixture") { closeCount += 1 }
        let window = try mount(old)
        defer { old.stop(); window.isHidden = true; window.rootViewController = nil }
        let close = try button("stream.close", in: old)
        close.sendActions(for: .touchUpInside)
        close.sendActions(for: .touchUpInside)
        XCTAssertEqual(closeCount, 1)
        XCTAssertNotNil(StreamPlaybackEngine.retiringPlayer)

        let next = StreamPlayerViewController(url: source, title: "Native fixture", onClose: {})
        defer { next.stop() }
        next.loadViewIfNeeded()
        let layer = try XCTUnwrap(descendants(next.view).compactMap { $0.layer as? AVPlayerLayer }.first)
        XCTAssertNil(layer.player, "The new decoder started during VLC teardown.")
        try await eventually("The next item did not start after VLC teardown") {
            StreamPlaybackEngine.retiringPlayer == nil && layer.player?.currentItem != nil
        }
        close.sendActions(for: .touchUpInside)
        XCTAssertEqual(closeCount, 1)
        XCTAssertNotNil(layer.player)
    }

    @MainActor
    func testNativeMP4DisplaysAdvancingFramesAndControlsStopOnChildRemoval() async throws {
        let source = try fixture()
        XCTAssertEqual(MediaLink.engine(for: source), .native)
        let controller = StreamPlayerViewController(url: source, title: "Native playback fixture", onClose: {})
        let window = try mount(controller)
        defer { controller.stop(); window.isHidden = true; window.rootViewController = nil }

        let layer = try XCTUnwrap(descendants(controller.view).compactMap { $0.layer as? AVPlayerLayer }.first)
        try await eventually("Native fixture did not get a player") { layer.player != nil }
        let player = try XCTUnwrap(layer.player)
        let item = try XCTUnwrap(player.currentItem)
        try await eventually("Native player did not decode/display the owned MP4") {
            layer.isReadyForDisplay && item.presentationSize.width > 0 && item.presentationSize.height > 0 &&
            player.timeControlStatus == .playing && player.currentTime().seconds > 0.35
        }
        XCTAssertGreaterThan(item.duration.seconds, 90, "Seeking requires the continuous fixture, not the short source clip.")
        let before = player.currentTime().seconds
        try await eventually("Native playback time did not advance", timeout: .seconds(4)) {
            player.currentTime().seconds > before + 0.35
        }

        try tap("stream.playPause", in: controller)
        try await eventually("Native pause control did not pause", timeout: .seconds(4)) { player.timeControlStatus == .paused }
        let paused = player.currentTime().seconds
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(player.currentTime().seconds, paused, accuracy: 0.25)
        try tap("stream.playPause", in: controller)
        try await eventually("Native resume control did not resume", timeout: .seconds(4)) {
            player.timeControlStatus == .playing && player.currentTime().seconds > paused + 0.3
        }
        let forward = try button("stream.forward", in: controller)
        let backward = try button("stream.backward", in: controller)
        try await eventually("Native seek controls never became available", timeout: .seconds(4)) { forward.isEnabled && backward.isEnabled }
        let forwardTarget = player.currentTime().seconds + 15
        try tap("stream.forward", in: controller)
        try await eventually("Native +15 second control did not seek", timeout: .seconds(4)) {
            abs(player.currentTime().seconds - forwardTarget) < 3
        }
        let backwardTarget = max(0, player.currentTime().seconds - 15)
        try tap("stream.backward", in: controller)
        try await eventually("Native -15 second control did not seek", timeout: .seconds(4)) {
            abs(player.currentTime().seconds - backwardTarget) < 3
        }
        try tap("stream.mute", in: controller)
        XCTAssertTrue(player.isMuted)
        try tap("stream.mute", in: controller)
        XCTAssertFalse(player.isMuted)
        try tap("stream.fill", in: controller)
        XCTAssertEqual(layer.videoGravity, .resize)
        try tap("stream.fill", in: controller)
        XCTAssertEqual(layer.videoGravity, .resizeAspect)

        // Match the real car parent's manual child removal, which need not deliver viewDidDisappear.
        controller.willMove(toParent: nil)
        controller.view.removeFromSuperview()
        controller.removeFromParent()
        XCTAssertNil(layer.player)
        XCTAssertEqual(player.rate, 0)
        XCTAssertNil(player.currentItem)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNil(player.currentItem)
        XCTAssertEqual(player.rate, 0)
    }

    @MainActor
    private func observeVLC(_ url: URL, into observation: VLCPlayerObservation) -> [NSObjectProtocol] {
        [VLCMediaPlayer.stateChangedNotification, VLCMediaPlayer.timeChangedNotification].map { name in
            // VLC 4's default event delivery runs inline on its event thread. Never make
            // that thread wait for the main queue while UI polling can enter libVLC.
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
                guard let player = note.object as? VLCMediaPlayer else { return }
                Task { @MainActor [weak observation] in
                    guard let observation, observation.isActive,
                          player.media?.url?.standardizedFileURL == url.standardizedFileURL else { return }
                    observation.player = player
                }
            }
        }
    }

    @MainActor
    func testParkedChannelFillsScreenAcrossVLCFallbackAndResize() async throws {
        await StreamPlaybackEngine.retiringPlayer?.value
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("channel.mp4")
        try FileManager.default.copyItem(at: fixture(), to: url)
        let observation = VLCPlayerObservation()
        let observers = observeVLC(url, into: observation)
        defer {
            observation.isActive = false
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }
        var closes = 0
        let stream = StreamPlayerViewController(url: url, title: "Channel", channelID: "fixture",
            embeddedCarChannel: true, history: IPTVStore(directory: directory)) { closes += 1 }
        let window = try mount(stream)
        defer { stream.stop(); window.isHidden = true; window.rootViewController = nil }
        stream.view.frame = CGRect(x: 0, y: 80, width: 480, height: 300)
        stream.view.layoutIfNeeded()
        let layer = try XCTUnwrap(stream.view.subviews.compactMap { $0.layer as? AVPlayerLayer }.first)
        let fill = try button("stream.fill", in: stream)
        let controls = try XCTUnwrap(fill.superview)
        let back = try button("stream.close", in: stream)
        try await eventually("Channel did not start with only the back button visible") {
            layer.isReadyForDisplay && layer.player?.timeControlStatus == .playing && controls.isHidden
        }
        XCTAssertFalse(back.isHidden)
        XCTAssertEqual(layer.videoGravity, .resize)
        XCTAssertEqual(layer.frame, stream.view.bounds)
        stream.surfaceTapped()
        XCTAssertFalse(controls.isHidden)
        try tap("stream.fill", in: stream)
        XCTAssertEqual(layer.videoGravity, .resizeAspect)
        try tap("stream.fill", in: stream)
        XCTAssertEqual(layer.videoGravity, .resize)
        let item = try XCTUnwrap(layer.player?.currentItem)
        NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: item)
        try await eventually("VLC did not fill the channel view after fallback") {
            guard let player = observation.player, player.hasVideoOut, player.isPlaying else { return false }
            return player.videoAspectRatio == "48000:30000" && controls.isHidden
        }
        let player = try XCTUnwrap(observation.player)
        let media = try XCTUnwrap(player.media)
        stream.view.frame.size = CGSize(width: 768, height: 320)
        stream.view.layoutIfNeeded()
        let pictures = media.statistics.displayedPictures
        try await eventually("VLC did not continue displaying frames at the new size", timeout: .seconds(4)) {
            player.videoAspectRatio == "76800:32000" && media.statistics.displayedPictures > pictures
        }
        stream.surfaceTapped()
        XCTAssertFalse(controls.isHidden)
        try tap("stream.fill", in: stream)
        XCTAssertTrue(player.videoAspectRatio?.isEmpty ?? true)
        try tap("stream.fill", in: stream)
        XCTAssertEqual(player.videoAspectRatio, "76800:32000")
        stream.surfaceTapped()
        XCTAssertTrue(controls.isHidden)
        XCTAssertFalse(back.isHidden)
        try tap("stream.close", in: stream)
        XCTAssertEqual(closes, 1)
        XCTAssertNil(player.drawable)
        await StreamPlaybackEngine.retiringPlayer?.value
    }

    @MainActor
    func testAudioOnlyAndPhoneChannelsKeepOriginalLayout() throws {
        let source = try fixture()
        for audioOnly in [false, true] {
            let stream = StreamPlayerViewController(url: source, title: "Channel", audioOnly: audioOnly,
                channelID: "fixture", embeddedCarChannel: audioOnly, onClose: {})
            defer { stream.stop() }
            stream.view.frame = CGRect(x: 0, y: 0, width: 480, height: 300)
            stream.view.layoutIfNeeded()
            let layer = try XCTUnwrap(stream.view.subviews.compactMap { $0.layer as? AVPlayerLayer }.first)
            XCTAssertEqual(layer.videoGravity, .resizeAspect)
            XCTAssertEqual(try button("stream.fill", in: stream).isHidden, audioOnly)
            XCTAssertLessThan(try button("stream.close", in: stream).frame.maxX, stream.view.bounds.midX)
        }
    }

    @MainActor
    func testVLCAlternateEngineDecodesOwnedMP4AndHonorsControlsAndClose() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("CarPlayVideo-VLCTest-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // The bytes remain MP4. The alias selects the app's alternate-engine route without a
        // production test hook; this deliberately does NOT claim MKV-container or RTSP support.
        let alias = directory.appendingPathComponent("owned-mp4-through-vlc.mkv")
        try FileManager.default.copyItem(at: fixture(), to: alias)
        XCTAssertEqual(MediaLink.engine(for: alias), .vlc)

        let observation = VLCPlayerObservation()
        let observers = observeVLC(alias, into: observation)
        defer {
            observation.isActive = false
            observation.player = nil
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            print("CARPLAYVIDEO_STREAM_TEST VLC observers.cleaned")
        }
        var closeCount = 0
        let controller = StreamPlayerViewController(url: alias, title: "VLC MP4 playback fixture", onClose: { closeCount += 1 })
        print("CARPLAYVIDEO_STREAM_TEST VLC mount.begin")
        let window = try mount(controller)
        print("CARPLAYVIDEO_STREAM_TEST VLC mount.finished")
        defer {
            print("CARPLAYVIDEO_STREAM_TEST VLC cleanup.begin")
            controller.stop()
            window.isHidden = true
            window.rootViewController = nil
            print("CARPLAYVIDEO_STREAM_TEST VLC cleanup.finished")
        }

        try await eventually("VLC did not decode and display the owned MP4 through its alternate-engine route") {
            guard let player = observation.player, let media = player.media else { return false }
            let stats = media.statistics
            return player.isPlaying && player.hasVideoOut && player.videoSize.width > 0 &&
                stats.decodedVideo > 0 && stats.displayedPictures > 0 && player.time.intValue > 350
        }
        print("CARPLAYVIDEO_STREAM_TEST VLC first-frame.decoded-displayed")
        let player = try XCTUnwrap(observation.player)
        let media = try XCTUnwrap(player.media)
        let surface = try XCTUnwrap(player.drawable as? UIView)
        XCTAssertTrue(surface.isDescendant(of: controller.view))
        let initialPictures = media.statistics.displayedPictures
        let before = player.time.intValue
        try await eventually("VLC frame count and playback time did not advance", timeout: .seconds(4)) {
            player.time.intValue > before + 350 && media.statistics.displayedPictures > initialPictures
        }

        print("CARPLAYVIDEO_STREAM_TEST VLC pause.begin")
        try tap("stream.playPause", in: controller)
        try await eventually("VLC pause control did not pause", timeout: .seconds(4)) { player.state == .paused }
        let paused = player.time.intValue
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertLessThanOrEqual(abs(Int64(player.time.intValue) - Int64(paused)), 350)
        print("CARPLAYVIDEO_STREAM_TEST VLC pause.finished.resume.begin")
        try tap("stream.playPause", in: controller)
        try await eventually("VLC resume control did not resume", timeout: .seconds(4)) {
            player.isPlaying && player.time.intValue > paused + 300
        }
        print("CARPLAYVIDEO_STREAM_TEST VLC resume.finished")
        let forward = try button("stream.forward", in: controller)
        let backward = try button("stream.backward", in: controller)
        try await eventually("VLC seek controls never became available", timeout: .seconds(4)) {
            player.isSeekable && forward.isEnabled && backward.isEnabled
        }
        let forwardTarget = Int64(player.time.intValue) + 15_000
        print("CARPLAYVIDEO_STREAM_TEST VLC seek-forward.begin")
        try tap("stream.forward", in: controller)
        try await eventually("VLC +15 second control did not seek", timeout: .seconds(5)) {
            abs(Int64(player.time.intValue) - forwardTarget) < 3_000
        }
        print("CARPLAYVIDEO_STREAM_TEST VLC seek-forward.finished")
        let backwardTarget = max(0, Int64(player.time.intValue) - 15_000)
        print("CARPLAYVIDEO_STREAM_TEST VLC seek-backward.begin")
        try tap("stream.backward", in: controller)
        try await eventually("VLC -15 second control did not seek", timeout: .seconds(5)) {
            abs(Int64(player.time.intValue) - backwardTarget) < 3_000
        }
        print("CARPLAYVIDEO_STREAM_TEST VLC seek-backward.finished")
        // The owned long fixture is deliberately silent, so mute is checked as control intent;
        // this test does not claim to verify audible samples or audio-device routing.
        try tap("stream.mute", in: controller)
        XCTAssertEqual(try button("stream.mute", in: controller).accessibilityLabel, String(localized: "Sesi aç"))
        try tap("stream.mute", in: controller)
        XCTAssertEqual(try button("stream.mute", in: controller).accessibilityLabel, String(localized: "Sesi kapat"))
        try tap("stream.fill", in: controller)
        XCTAssertEqual(player.videoAspectRatio, "\(Int(surface.bounds.width * 100)):\(Int(surface.bounds.height * 100))")
        try tap("stream.fill", in: controller)
        XCTAssertTrue(player.videoAspectRatio?.isEmpty ?? true)

        print("CARPLAYVIDEO_STREAM_TEST VLC close.begin")
        try tap("stream.close", in: controller)
        print("CARPLAYVIDEO_STREAM_TEST VLC close.action-returned")
        XCTAssertEqual(closeCount, 1)
        XCTAssertNil(player.drawable)
        try await eventually("VLC decoder did not stop after close", timeout: .seconds(5)) {
            !player.isPlaying && player.state == .stopped
        }
        let stoppedPictures = media.statistics.displayedPictures
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(media.statistics.displayedPictures, stoppedPictures)
        controller.stop() // Repeated lifecycle cleanup must not re-fire the close callback.
        XCTAssertEqual(closeCount, 1)
        print("CARPLAYVIDEO_STREAM_TEST VLC close.finished")
    }
}
