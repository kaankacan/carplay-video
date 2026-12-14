import AVFoundation
import Foundation
import MediaPlayer

@MainActor
final class CarVideoPlayer {
    static let willTakePlayback = Notification.Name("CarPlayVideoCarWillTakePlayback")
    static let phoneWillTakePlayback = Notification.Name("CarPlayVideoPhoneWillTakePlayback")

    private(set) var player: AVPlayer?
    private var nowPlaying: MPNowPlayingSession?
    private var errorHandler: ((String) -> Void)?
    private var itemStatus: NSKeyValueObservation?
    private var durationObservation: NSKeyValueObservation?
    private var trialTimeObserver: Any?
    private var audioOnlyTracks: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var remoteTargets: [(MPRemoteCommand, Any)] = []

    func playDiagnostic(onError: @escaping (String) -> Void) {
        guard let url = Bundle.main.url(forResource: "playback-demo", withExtension: "mp4") else {
            onError(NSLocalizedString("Görüntü ve ses testi bu sürümde bulunamadı.", comment: ""))
            return
        }
        play(url: url, title: NSLocalizedString("Görüntü ve ses testi", comment: ""), onError: onError)
    }

    @discardableResult
    func play(url: URL, title: String, mediaType: MPNowPlayingInfoMediaType = .video,
              onError: @escaping (String) -> Void) -> Bool {
        stop()
        NotificationCenter.default.post(name: Self.willTakePlayback, object: nil)
        do {
            try configureRoute(for: mediaType)
        } catch {
            onError(String(localized: "Ses çıkışı açılamadı. Bağlantıyı kontrol edip yeniden dene."))
            return false
        }

        let item = AVPlayerItem(url: url)
        var metadata: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyMediaType: mediaType.rawValue
        ]
        if mediaType == .video { metadata[MPMediaItemPropertyArtist] = "CarPlayVideo" }
        item.nowPlayingInfo = metadata
        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = mediaType == .video
        self.player = player
        self.errorHandler = onError
        let session = MPNowPlayingSession(players: [player])
        session.automaticallyPublishesNowPlayingInfo = true
        self.nowPlaying = session
        observePlayback(of: player, item: item)
        registerCommands(in: session.remoteCommandCenter, for: player)
        if mediaType == .audio {
            suppressVideoTracks(in: item)
            let seekCommand = session.remoteCommandCenter.changePlaybackPositionCommand
            seekCommand.isEnabled = false
            durationObservation = item.observe(\.duration, options: [.initial, .new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    guard self?.player?.currentItem === item else { return }
                    let duration = item.duration.seconds
                    seekCommand.isEnabled = duration.isFinite && duration > 0
                }
            }
        }
        session.becomeActiveIfPossible(completion: nil)
        player.play()
        return true
    }

    private func configureRoute(for mediaType: MPNowPlayingInfoMediaType) throws {
        let session = AVAudioSession.sharedInstance()
        if mediaType == .audio {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        } else {
            try session.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        }
        try session.setActive(true)
    }

    func observeTrialProgress(_ record: @escaping (Int, Bool) -> Void) {
        guard let player, trialTimeObserver == nil else { return }
        let marks = [1, 3, 6, 15, 30].map { NSValue(time: CMTime(value: Int64($0), timescale: 1)) }
        trialTimeObserver = player.addBoundaryTimeObserver(forTimes: marks, queue: .main) { [weak self, weak player] in
            MainActor.assumeIsolated {
                guard let player, self?.player === player, self?.trialTimeObserver != nil else { return }
                let seconds = player.currentTime().seconds
                if seconds.isFinite { record(Int(seconds.rounded()), player.isExternalPlaybackActive) }
            }
        }
    }

    private func stopTrialProgress(on player: AVPlayer) {
        if let trialTimeObserver { player.removeTimeObserver(trialTimeObserver) }
        trialTimeObserver = nil
    }

    func switchToAudioOnly() {
        guard let player, let item = player.currentItem, player.allowsExternalPlayback else { return }
        stopTrialProgress(on: player)
        player.allowsExternalPlayback = false
        suppressVideoTracks(in: item)
        item.nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        do {
            try configureRoute(for: .audio)
        } catch {
            fail(String(localized: "Yalnızca ses çıkışına geçilemedi. Oynatma durduruldu."))
        }
    }

    private func suppressVideoTracks(in item: AVPlayerItem) {
        func disableVideo(_ item: AVPlayerItem) {
            for track in item.tracks where track.assetTrack?.mediaType == .video {
                track.isEnabled = false
            }
        }
        disableVideo(item)
        audioOnlyTracks = item.observe(\.tracks, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard self?.player?.currentItem === item else { return }
                disableVideo(item)
            }
        }
    }

    func stop() {
        guard let player else { return }
        self.player = nil
        stopTrialProgress(on: player)
        itemStatus?.invalidate()
        itemStatus = nil
        durationObservation?.invalidate()
        durationObservation = nil
        audioOnlyTracks?.invalidate()
        audioOnlyTracks = nil
        notifications.forEach { NotificationCenter.default.removeObserver($0) }
        notifications.removeAll()
        remoteTargets.forEach { $0.0.removeTarget($0.1) }
        remoteTargets.removeAll()
        player.pause()
        player.currentItem?.nowPlayingInfo = nil
        player.replaceCurrentItem(with: nil)
        nowPlaying = nil
        errorHandler = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func fail(_ message: String) {
        let report = errorHandler
        stop()
        report?(message)
    }

    private func observePlayback(of player: AVPlayer, item: AVPlayerItem) {
        itemStatus = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self, self.player?.currentItem === item, item.status == .failed else { return }
                self.fail(String(localized: "İçerik açılamadı. Yeniden dene."))
            }
        }
        observe(.AVPlayerItemDidPlayToEndTime, object: item, player: player) { owner, _ in owner.stop() }
        observe(.AVPlayerItemFailedToPlayToEndTime, object: item, player: player) { owner, _ in
            owner.fail(String(localized: "Oynatma kesildi. İnternet bağlantını kontrol edip yeniden deneyebilirsin."))
        }
        observe(Self.phoneWillTakePlayback, object: nil, player: player) { owner, _ in owner.stop() }
        observe(AVAudioSession.interruptionNotification, object: nil, player: player) { owner, note in
            guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
                  type.uintValue == AVAudioSession.InterruptionType.began.rawValue else { return }
            owner.player?.pause()
        }
    }

    private func observe(_ name: Notification.Name, object: Any?, player: AVPlayer,
                         handler: @escaping @MainActor (CarVideoPlayer, Notification) -> Void) {
        let token = NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
            [weak self, weak player] note in
            MainActor.assumeIsolated {
                guard let self, let player, self.player === player else { return }
                handler(self, note)
            }
        }
        notifications.append(token)
    }

    private enum PlaybackAction {
        case play, pause, toggle, seek(TimeInterval)
    }

    private func registerCommands(in center: MPRemoteCommandCenter, for player: AVPlayer) {
        bind(center.playCommand, player: player) { _ in .play }
        bind(center.pauseCommand, player: player) { _ in .pause }
        bind(center.togglePlayPauseCommand, player: player) { _ in .toggle }
        bind(center.changePlaybackPositionCommand, player: player) { event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
                  position.isFinite else { return nil }
            return .seek(position)
        }
    }

    private func bind(_ command: MPRemoteCommand, player: AVPlayer,
                      decode: @escaping (MPRemoteCommandEvent) -> PlaybackAction?) {
        command.isEnabled = true
        let target = command.addTarget { [weak self, weak player] event in
            guard let action = decode(event), let player else { return .commandFailed }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.player === player else { return }
                switch action {
                case .pause: player.pause()
                case .toggle where player.timeControlStatus != .paused: player.pause()
                case .play, .toggle:
                    do {
                        try AVAudioSession.sharedInstance().setActive(true)
                        player.play()
                    } catch { self.fail(String(localized: "Ses çıkışı açılamadı. Bağlantıyı kontrol edip yeniden dene.")) }
                case .seek(let seconds):
                    guard let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }
                    player.seek(to: CMTime(seconds: min(max(seconds, 0), duration), preferredTimescale: 600))
                }
            }
            return .success
        }
        remoteTargets.append((command, target))
    }
}
