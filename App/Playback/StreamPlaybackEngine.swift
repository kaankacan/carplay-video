import AVFoundation
import Combine
import UIKit
import VLCKit

private final class StreamVideoSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

// A closing player may still be using the shared audio session. Only its
// current owner may deactivate it once the decoder has stopped. The observer
// outlives the old controller, but never the bounded retirement task.
@MainActor
final class StreamAudioRelease {
    static let takeoverEvents = [
        CarVideoPlayer.phoneWillTakePlayback, CarVideoPlayer.willTakePlayback, ScreenCastSession.willStart
    ]

    private var pending = true
    private var observer: AnyCancellable?

    init(center: NotificationCenter = .default, queuedStreamsWait: Bool = false) {
        let events = Self.takeoverEvents.map { center.publisher(for: $0) }
        // All playback ownership announcements are synchronous on the main actor.
        observer = Publishers.MergeMany(events).sink { [weak self] note in
            // StreamPlayerViewController waits for retiringPlayer *before* activating
            // its session. Its selection may still be cancelled during the debounce.
            if queuedStreamsWait, note.object is StreamPlayerViewController { return }
            self?.pending = false
        }
    }

    func finish(_ deactivate: () -> Void) {
        observer = nil
        guard pending else { return }
        pending = false
        deactivate()
    }
}

@MainActor
final class StreamPlaybackEngine {
    private enum VLCAudioProbe {
        case initial, waiting(ContinuousClock.Instant), retry(ContinuousClock.Instant), finished
    }

    private let nativeSurface = StreamVideoSurface()
    private let vlcSurface = UIView()
    private var nativePlayer: AVPlayer?
    private var vlcPlayer: VLCMediaPlayer?
    private var pendingVLCFill = false
    private var vlcAudioProbe: VLCAudioProbe = .finished
    private var observation: NSKeyValueObservation?
    private var nativeFailure: NSObjectProtocol?

    let embeddedCarChannel: Bool
    private var previousAudio: ChannelAudioConfiguration?

    init(embeddedCarChannel: Bool = false) {
        self.embeddedCarChannel = embeddedCarChannel
    }

    func activateAudio(audioOnly: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if embeddedCarChannel {
            // The channel is drawn directly into our car view. It does not need
            // the shared long-form video route used by the system video player.
            let before = ChannelAudioConfiguration(session)
            do {
                try session.setCategory(.playback, mode: .moviePlayback, policy: .default)
                try session.setActive(true)
                previousAudio = before
            } catch {
                // setCategory may succeed even if activation is denied.
                do { try before.restore(on: session) }
                catch { PlaybackDiagnostics.record(.channelRestoreError) }
                throw error
            }
        } else {
            try session.setCategory(.playback, mode: audioOnly ? .default : .moviePlayback,
                                    policy: audioOnly ? .longFormAudio : .longFormVideo)
            try session.setActive(true)
        }
    }

    // Browser and stream entry points already await this task. It now covers
    // embedded AVPlayer channels as well as asynchronous VLC shutdown.
    private(set) static var retiringPlayer: Task<Void, Never>?

    var surfaces: [UIView] { [nativeSurface, vlcSurface] }
    var isPlaying: Bool { nativePlayer?.timeControlStatus == .playing || vlcPlayer?.isPlaying == true }
    var hasVLCError: Bool { vlcPlayer?.state == .error }
    var isSeekable: Bool {
        if vlcPlayer?.isSeekable == true { return true }
        guard let item = nativePlayer?.currentItem else { return false }
        let duration = item.duration.seconds
        return duration.isFinite && duration > 0 && !item.seekableTimeRanges.isEmpty
    }
    var isMuted = false { didSet { updateMute() } }

    func openNative(_ url: URL, audioOnly: Bool, isChannel: Bool, onFailure: @escaping @MainActor () -> Void) {
        resetNativePlayer()
        vlcSurface.isHidden = true
        nativeSurface.isHidden = audioOnly
        let item = AVPlayerItem(url: url)
        if isChannel { item.preferredForwardBufferDuration = 6 }
        let player: AVPlayer
        if embeddedCarChannel {
            player = AVPlayer()
            player.allowsExternalPlayback = false
            player.replaceCurrentItem(with: item)
        } else {
            player = AVPlayer(playerItem: item)
        }
        nativePlayer = player
        nativeSurface.playerLayer.player = player
        updateMute()
        observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard self?.nativePlayer?.currentItem === item, item.status == .failed else { return }
                onFailure()
            }
        }
        nativeFailure = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: nil
        ) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let item, self?.nativePlayer?.currentItem === item else { return }
                onFailure()
            }
        }
        player.play()
    }

    func openVLC(_ url: URL, audioOnly: Bool, fillsScreen: Bool) -> Bool {
        resetNativePlayer()
        nativeSurface.isHidden = true
        vlcSurface.isHidden = audioOnly
        guard let media = VLCMedia(url: url) else { return false }
        // Playlist metadata stays outside VLC options.
        media.addOption(":network-caching=1200")
        if url.scheme?.lowercased() == "rtsp" { media.addOption(":rtsp-tcp") }
        if audioOnly { media.addOption(":no-video") }
        let player = VLCMediaPlayer(options: ["--quiet", "--no-video-title-show"])
        vlcPlayer = player
        vlcAudioProbe = embeddedCarChannel ? .initial : .finished
        player.drawable = audioOnly ? nil : vlcSurface
        player.media = media
        updateMute()
        applySizing(fillsScreen: fillsScreen)
        player.play()
        return true
    }

    func updateMute() {
        // VLC can create its audio controller after the stream starts.
        if let player = nativePlayer, player.isMuted != isMuted { player.isMuted = isMuted }
        if let audio = vlcPlayer?.audio, audio.isMuted != isMuted { audio.isMuted = isMuted }
    }

    // Use the existing playback clock. VLC counts buffers sent to its output,
    // which cannot tell us whether an external speaker was audible.
    func checkVLCAudio(playing: Bool) {
        if case .finished = vlcAudioProbe { return }
        guard playing, !isMuted else {
            if case .waiting = vlcAudioProbe { vlcAudioProbe = .initial }
            return
        }
        let now = ContinuousClock.now
        switch vlcAudioProbe {
        case .waiting(let due), .retry(let due):
            guard now >= due else { return }
        case .initial: break
        case .finished: return
        }
        guard let stats = vlcPlayer?.media?.statistics else { return }
        if stats.playedAudioBuffers > 0 {
            PlaybackDiagnostics.record(.vlcAudioOutput)
            vlcAudioProbe = .finished
        } else if case .initial = vlcAudioProbe {
            vlcAudioProbe = .waiting(now.advanced(by: .seconds(4)))
        } else {
            // Report missing audio once. A track can appear late on live streams.
            if case .waiting = vlcAudioProbe {
                PlaybackDiagnostics.record(stats.decodedAudio > 0 ? .vlcNoAudioOutput : .vlcNoDecodedAudio)
            }
            vlcAudioProbe = .retry(now.advanced(by: .seconds(10)))
        }
    }

    func play() {
        nativePlayer?.play()
        vlcPlayer?.play()
    }

    func pause() {
        nativePlayer?.pause()
        vlcPlayer?.pause()
    }

    private static func deactivateAudio() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            // A later retry could deactivate another owner. Record only the code.
            NSLog("CarPlayVideo stream deactivation failed (%ld)", (error as NSError).code)
        }
    }

    func stop(releaseAudio: Bool = false) {
        vlcAudioProbe = .finished
        pendingVLCFill = false
        let before = previousAudio
        previousAudio = nil
        let retiringNative = nativePlayer
        resetNativePlayer()
        guard let player = vlcPlayer else {
            guard releaseAudio else { return }
            guard let before else { Self.deactivateAudio(); return }
            let release = StreamAudioRelease(queuedStreamsWait: true)
            Self.retiringPlayer = Task { @MainActor [weak retiringNative] in
                defer { Self.retiringPlayer = nil }
                // Give AVFoundation a chance to drop its player after the layer,
                // item and observers detach. Never block the main queue or wait
                // indefinitely for a framework-held reference.
                for _ in 0..<12 {
                    if retiringNative == nil { break }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                release.finish { before.endChannel() }
            }
            return
        }
        vlcPlayer = nil
        let release = releaseAudio ? StreamAudioRelease(queuedStreamsWait: before != nil) : nil
        // In VLCKit 4 play() is queued, whereas stop() goes directly to libVLC.
        // Detach output first. A queued play can still arrive after the stop,
        // so keep the player and surface alive until the state has settled.
        let surface = vlcSurface
        player.drawable = nil
        player.stop()
        Self.retiringPlayer = Task { @MainActor in
            defer {
                withExtendedLifetime(surface) {}
                release?.finish {
                    if let before { before.endChannel() }
                    else { Self.deactivateAudio() }
                }
                Self.retiringPlayer = nil
            }
            // Bound the wait for unreachable or malformed streams.
            var stoppedSamples = 0
            var retriedStop = false
            for tick in 0..<80 {
                try? await Task.sleep(for: .milliseconds(50))
                let state = player.state
                if (state == .stopped || state == .error) && !player.isPlaying {
                    stoppedSamples += 1
                    if stoppedSamples >= 2 { break }
                } else {
                    stoppedSamples = 0
                    // A queued play can still be connecting or buffering when
                    // the old view is gone. Reassert stop once, even in that case.
                    if !retriedStop && tick >= 3 {
                        retriedStop = true
                        player.stop()
                    }
                }
            }
        }
    }

    func seek(by seconds: Double) {
        if let player = nativePlayer, let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 {
            let target = min(max(0, player.currentTime().seconds + seconds), max(0, duration - 0.2))
            player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        } else if let player = vlcPlayer, player.isSeekable {
            player.jump(withOffset: Int32(seconds * 1000))
        }
    }

    func applySizing(fillsScreen: Bool) {
        nativeSurface.playerLayer.videoGravity = fillsScreen ? .resize : .resizeAspect
        pendingVLCFill = false
        if let player = vlcPlayer, vlcSurface.bounds.width > 0, vlcSurface.bounds.height > 0 {
            // A live stream may start audio before VLC creates its video output.
            pendingVLCFill = embeddedCarChannel && fillsScreen && !player.hasVideoOut
            player.videoAspectRatio = fillsScreen
                ? "\(Int(vlcSurface.bounds.width * 100)):\(Int(vlcSurface.bounds.height * 100))" : nil
            player.scaleFactor = 0
        }
    }

    func refreshPendingVLCFill() {
        guard pendingVLCFill, vlcPlayer?.hasVideoOut == true else { return }
        applySizing(fillsScreen: true)
    }

    private func resetNativePlayer() {
        observation?.invalidate()
        observation = nil
        if let nativeFailure { NotificationCenter.default.removeObserver(nativeFailure) }
        nativeFailure = nil
        guard let player = nativePlayer else { return }
        nativePlayer = nil
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        player.currentItem?.asset.cancelLoading()
        nativeSurface.playerLayer.player = nil
        player.replaceCurrentItem(with: nil)
    }
}
