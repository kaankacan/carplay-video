import AVFoundation
import UIKit

@MainActor
final class StreamPlayerViewController: UIViewController, UIGestureRecognizerDelegate {
    private let url: URL
    private let mediaTitle: String
    private let audioOnly: Bool
    private let onClose: () -> Void
    private let channelID: String?
    private let playback: StreamPlaybackEngine
    private let history: IPTVStore?
    private let controls = UIStackView()
    private let status = UILabel()
    private let heading = UILabel()
    private let playButton = UIButton(type: .system)
    private let fillButton = UIButton(type: .system)
    private let backward = UIButton(type: .system)
    private let forward = UIButton(type: .system)
    private let muteButton = UIButton(type: .system)
    private var pendingOpen: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var interruption: NSObjectProtocol?
    private var ownershipObservers: [NSObjectProtocol] = []
    private var attemptedVLC = false
    private var isStopped = true
    private var hasFailed = false
    var isPlaybackActive: Bool {
        !audioOnly && !isStopped && !hasFailed && !requestedPause && playback.isPlaying
    }
    private var hasStarted = false
    private var requestedPause = false
    private var fillsScreen: Bool
    private var ownsAudio = false
    private(set) var activatedCarChannel = false
    private(set) var startupDeadline: ContinuousClock.Instant?
    private var sessionID = UUID()

    init(url: URL, title: String, audioOnly: Bool = false, channelID: String? = nil,
         embeddedCarChannel: Bool = false, history: IPTVStore? = nil, onClose: @escaping () -> Void) {
        let carVideo = embeddedCarChannel && channelID != nil && !audioOnly
        playback = StreamPlaybackEngine(embeddedCarChannel: carVideo)
        fillsScreen = carVideo
        self.history = history
        self.url = url
        mediaTitle = title.isEmpty ? MediaLink.displayName(for: url) : String(title.prefix(160))
        self.audioOnly = audioOnly
        self.channelID = channelID
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "stream.player"
        for surface in playback.surfaces {
            surface.backgroundColor = .black
            surface.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(surface)
            NSLayoutConstraint.activate([
                surface.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                surface.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                surface.topAnchor.constraint(equalTo: view.topAnchor),
                surface.bottomAnchor.constraint(equalTo: view.bottomAnchor)
            ])
        }
        heading.text = mediaTitle
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.textColor = .white
        heading.numberOfLines = 1
        heading.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(heading)
        installBackButton()
        status.textColor = .white
        status.font = .systemFont(ofSize: 16, weight: .medium)
        status.numberOfLines = 3
        status.textAlignment = .center
        status.translatesAutoresizingMaskIntoConstraints = false
        status.accessibilityIdentifier = "stream.status"
        view.addSubview(status)
        configureButton(backward, symbol: "gobackward.15", label: "15 saniye geri", id: "stream.backward") { [weak self] in self?.seek(by: -15) }
        configureButton(playButton, symbol: "pause.fill", label: String(localized: "Duraklat"), id: "stream.playPause") { [weak self] in self?.togglePlayback() }
        configureButton(forward, symbol: "goforward.15", label: "15 saniye ileri", id: "stream.forward") { [weak self] in self?.seek(by: 15) }
        configureButton(fillButton, symbol: "arrow.up.left.and.arrow.down.right", label: String(localized: "Ekranı doldur"), id: "stream.fill") { [weak self] in
            guard let self else { return }
            fillsScreen.toggle()
            playback.applySizing(fillsScreen: fillsScreen)
            updateSizingControl()
            showControls()
        }
        updateSizingControl()
        configureButton(muteButton, symbol: "speaker.wave.2.fill", label: String(localized: "Sesi kapat"), id: "stream.mute") { [weak self] in
            guard let self else { return }
            playback.isMuted.toggle()
            muteButton.setImage(UIImage(systemName: playback.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"), for: .normal)
            muteButton.accessibilityLabel = playback.isMuted ? String(localized: "Sesi aç") : String(localized: "Sesi kapat")
            showControls()
        }
        controls.axis = .horizontal
        controls.spacing = 10
        controls.distribution = .fillEqually
        for button in [backward, playButton, forward, muteButton, fillButton] { controls.addArrangedSubview(button) }
        fillButton.isHidden = audioOnly
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        NSLayoutConstraint.activate([
            status.centerXAnchor.constraint(equalTo: view.centerXAnchor), status.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            status.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 40),
            status.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -40),
            controls.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 10),
            controls.heightAnchor.constraint(equalToConstant: 38),
            controls.widthAnchor.constraint(equalToConstant: audioOnly ? 200 : 250)
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(surfaceTapped))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        open()
    }

    private func installBackButton() {
        let guide = view.safeAreaLayoutGuide
        let back = String(localized: "Geri")
        if playback.embeddedCarChannel {
            let button = CarVideoBackButton.install(in: view, label: back, id: "stream.close") { [weak self] in
                self?.close()
            }
            NSLayoutConstraint.activate([
                heading.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12),
                heading.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -8),
                heading.centerYAnchor.constraint(equalTo: button.centerYAnchor)
            ])
        } else {
            let button = UIButton(type: .system)
            configureButton(button, symbol: "chevron.backward", label: back, id: "stream.close") { [weak self] in
                self?.close()
            }
            button.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(button)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 7),
                button.topAnchor.constraint(equalTo: guide.topAnchor, constant: 5),
                button.widthAnchor.constraint(equalToConstant: 34),
                button.heightAnchor.constraint(equalToConstant: 34),
                heading.leadingAnchor.constraint(equalTo: button.trailingAnchor, constant: 10),
                heading.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
                heading.centerYAnchor.constraint(equalTo: button.centerYAnchor)
            ])
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        playback.applySizing(fillsScreen: fillsScreen)
    }

    override func willMove(toParent parent: UIViewController?) {
        if parent == nil { stop() }
        super.willMove(toParent: parent)
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); stop() }

    private func close(releaseAudio: Bool = true) {
        guard !isStopped else { return }
        stop(releaseAudio: releaseAudio)
        onClose()
    }

    func stop(releaseAudio: Bool = true) {
        guard !isStopped else { return }
        isStopped = true
        ownershipObservers.forEach { NotificationCenter.default.removeObserver($0) }
        ownershipObservers.removeAll()
        endPlayback(releaseAudio: releaseAudio)
    }

    private func endPlayback(releaseAudio: Bool) {
        startupDeadline = nil
        pendingOpen?.cancel(); pendingOpen = nil
        hideTask?.cancel(); hideTask = nil
        clock?.cancel(); clock = nil
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        let shouldDeactivate = ownsAudio && releaseAudio
        ownsAudio = false
        playback.stop(releaseAudio: shouldDeactivate)
    }

    private func open() {
        stop()
        sessionID = UUID()
        let id = sessionID
        isStopped = false
        hasFailed = false
        hasStarted = false
        requestedPause = false
        attemptedVLC = false
        status.text = String(localized: "Yayın açılıyor…")
        status.isHidden = false
        backward.isEnabled = false
        forward.isEnabled = false
        playButton.isEnabled = false
        playButton.setImage(UIImage(systemName: "pause.fill"), for: .normal)
        playButton.accessibilityLabel = String(localized: "Duraklat")
        let center = NotificationCenter.default
        for name in StreamAudioRelease.takeoverEvents {
            ownershipObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, self.sessionID == id, (note.object as? StreamPlayerViewController) !== self else { return }
                    // Another channel queues behind our shutdown. A browser or cast can
                    // already be taking over, so never deactivate underneath it.
                    self.close(releaseAudio: self.playback.embeddedCarChannel && note.object is StreamPlayerViewController)
                }
            })
        }
        center.post(name: CarVideoPlayer.phoneWillTakePlayback, object: self)
        guard !isStopped, sessionID == id else { return }
        center.post(name: CarVideoPlayer.willTakePlayback, object: self)
        guard !isStopped, sessionID == id else { return }

        // Display the selected title immediately, but avoid starting a network
        // request, audio session and decoder for every tap during channel surfing.
        let isChannel = channelID != nil
        if isChannel || StreamPlaybackEngine.retiringPlayer != nil {
            pendingOpen = Task { @MainActor [weak self] in
                if isChannel {
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                }
                while let shutdown = StreamPlaybackEngine.retiringPlayer {
                    guard !Task.isCancelled else { return }
                    await shutdown.value
                }
                guard !Task.isCancelled, let self, !self.isStopped, self.sessionID == id else { return }
                self.pendingOpen = nil
                self.startPlayback()
            }
        } else {
            startPlayback()
        }
    }

    private func startPlayback() {
        let id = sessionID
        do {
            try playback.activateAudio(audioOnly: audioOnly)
            ownsAudio = true
            if playback.embeddedCarChannel { activatedCarChannel = true }
        } catch {
            fail()
            status.text = String(localized: "Ses çıkışı açılamadı. Bağlantını kontrol edip yeniden dene.")
            return
        }
        playButton.isEnabled = true
        if MediaLink.engine(for: url) == .vlc { openVLC() } else { openNative() }
        guard !isStopped, !hasFailed, sessionID == id else { return }
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                               object: nil, queue: nil) { [weak self] note in
            guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
                  value.uintValue == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in
                guard let self, self.sessionID == id, !self.isStopped, !self.hasFailed else { return }
                // An interrupted connection has no playable item to pause. End
                // that attempt, so retry always creates a fresh audio session.
                if self.hasStarted { self.pause() }
                else { self.fail() }
            }
        }
        clock = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard !Task.isCancelled, let self, self.sessionID == id, !self.isStopped else { return }
                self.updateState()
            }
        }
        showControls()
    }

    private func openNative() {
        let id = sessionID
        startupDeadline = ContinuousClock.now.advanced(by: .seconds(12))
        PlaybackDiagnostics.record(.native)
        playback.openNative(url, audioOnly: audioOnly, isChannel: channelID != nil) { [weak self] in
            guard let self, self.sessionID == id, !self.attemptedVLC else { return }
            self.openVLC()
        }
    }

    private func openVLC() {
        guard !isStopped, !hasFailed else { return }
        guard !attemptedVLC else { return }
        guard !requestedPause else { fail(); return }
        attemptedVLC = true
        startupDeadline = ContinuousClock.now.advanced(by: .seconds(25))
        hasStarted = false
        playButton.isEnabled = false
        backward.isEnabled = false
        forward.isEnabled = false
        status.text = String(localized: "Alternatif oynatıcı deneniyor…")
        playButton.accessibilityLabel = status.text
        status.isHidden = false
        PlaybackDiagnostics.record(.vlc)
        guard playback.openVLC(url, audioOnly: audioOnly, fillsScreen: fillsScreen) else { fail(); return }
        showControls()
    }

    private func updateState() {
        guard !isStopped, !hasFailed else { return }
        playback.updateMute()
        let playing = playback.isPlaying
        if playback.hasVLCError { fail(); return }
        if playing {
            playback.refreshPendingVLCFill()
            if !hasStarted {
                hasStarted = true
                startupDeadline = nil
                playButton.isEnabled = true
                PlaybackDiagnostics.record(.playing)
                if let channelID { (history ?? .shared).didPlay(channelID) }
                if playback.embeddedCarChannel && !requestedPause { hideControls() }
                else { showControls() }
            }
            status.isHidden = !audioOnly
            status.text = audioOnly ? String(localized: "Yalnızca ses") + "\n" + mediaTitle : nil
        } else if let deadline = startupDeadline, ContinuousClock.now >= deadline {
            if !attemptedVLC { openVLC() } else { fail() }
            return
        }
        if attemptedVLC { playback.checkVLCAudio(playing: playing && !requestedPause) }
        if !hasStarted && attemptedVLC { return }
        backward.isEnabled = playback.isSeekable
        forward.isEnabled = backward.isEnabled
        if !hasStarted && !requestedPause {
            playButton.setImage(UIImage(systemName: "arrow.triangle.2.circlepath"), for: .normal)
            playButton.accessibilityLabel = String(localized: "Alternatif oynatıcıyı dene")
            return
        }
        playButton.setImage(UIImage(systemName: playing ? "pause.fill" : "play.fill"), for: .normal)
        playButton.accessibilityLabel = playing ? String(localized: "Duraklat") : String(localized: "Oynat")
    }

    private func fail() {
        guard !isStopped, !hasFailed else { return }
        PlaybackDiagnostics.record(.streamFailed)
        hasFailed = true
        endPlayback(releaseAudio: true)
        status.isHidden = false
        status.text = String(localized: "Yayın açılamadı. Adresi, bağlantını veya aboneliğini kontrol et.")
        playButton.isEnabled = true
        playButton.setImage(UIImage(systemName: "arrow.clockwise"), for: .normal)
        playButton.accessibilityLabel = String(localized: "Yeniden dene")
        backward.isEnabled = false; forward.isEnabled = false
        showControls()
    }

    private func pause() {
        requestedPause = true
        playback.pause()
        showControls(); updateState()
    }

    private func togglePlayback() {
        guard !isStopped, pendingOpen == nil else { return }
        if hasFailed { open(); return }
        if !hasStarted {
            // A tap queued before the loading button became disabled must not
            // enqueue another VLC play or restart this attempt's deadline.
            guard !attemptedVLC else { return }
            guard playback.isPlaying else { openVLC(); return }
            updateState()
            guard hasStarted, !hasFailed else { return }
        }
        if playback.isPlaying { pause(); return }
        if requestedPause {
            do { try AVAudioSession.sharedInstance().setActive(true) }
            catch { fail(); return }
        }
        requestedPause = false
        playback.play()
        showControls()
    }

    private func seek(by seconds: Double) {
        playback.seek(by: seconds)
        showControls()
    }

    private func updateSizingControl() {
        if playback.embeddedCarChannel {
            let icon = fillsScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            fillButton.setImage(UIImage(systemName: icon), for: .normal)
        }
        fillButton.tintColor = fillsScreen ? CarDashboardPalette.accent : .white
        fillButton.accessibilityLabel = fillsScreen ? String(localized: "Orijinal oran") : String(localized: "Ekranı doldur")
    }

    @objc func surfaceTapped() {
        if controls.isHidden { showControls() }
        else if !hasFailed && !audioOnly { hideControls() }
    }

    private func showControls() {
        hideTask?.cancel()
        controls.isHidden = false; heading.isHidden = false
        guard !audioOnly, !hasFailed, hasStarted, !requestedPause else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.hideControls()
        }
    }

    private func hideControls() { controls.isHidden = true; heading.isHidden = true }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var target = touch.view
        while let current = target {
            if current is UIControl { return false }
            target = current.superview
        }
        return true
    }

    private func configureButton(_ button: UIButton, symbol: String, label: String, id: String, action: @escaping () -> Void) {
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.tintColor = button === playButton ? CarDashboardPalette.ink : .white
        button.backgroundColor = button === playButton ? CarDashboardPalette.accent :
            CarDashboardPalette.surface.withAlphaComponent(0.94)
        button.setPreferredSymbolConfiguration(.init(pointSize: 16, weight: .semibold), forImageIn: .normal)
        button.layer.cornerRadius = 15
        button.layer.cornerCurve = .continuous
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }
}
