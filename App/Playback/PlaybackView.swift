import AVFoundation
import AVKit
import SwiftUI

struct PlaybackView: View {
    let item: MediaItem
    @ObservedObject var library: MediaLibrary

    var body: some View {
        GeometryReader { geometry in
            let height = min(max(200, geometry.size.width * 9 / 16),
                             max(200, geometry.size.height - 32))
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch item.kind {
                    case .youtube:
                        YouTubePlaybackView(videoID: item.youtubeID, position: item.position,
                                            height: height, save: save)
                    case .file, .stream:
                        if let url = library.url(for: item) {
                            NativePlaybackView(url: url, position: item.position, height: height, save: save)
                        } else {
                            ContentUnavailableView("Video bulunamadı", systemImage: "film",
                                description: Text("Dosyayı arşive yeniden ekleyebilirsin."))
                        }
                    }
                    HStack(spacing: 12) {
                        PlaybackRoutePicker(prioritizesVideo: !item.isAudio)
                            .frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("AirPlay çıkışı").font(.headline)
                            Text(item.isAudio ? NSLocalizedString("Bu yayını dinlemek için bir ses çıkışı seçebilirsin.", comment: "")
                                 : NSLocalizedString("Park hâlindeyken uyumlu bir araç ekranı seçebilirsin. Video desteği araca ve oynatıcıya bağlıdır.", comment: ""))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom)
            }
        }
        .id(item.id)
        .onAppear { NotificationCenter.default.post(name: CarVideoPlayer.phoneWillTakePlayback, object: nil) }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save(_ seconds: Double) {
        library.updateProgress(seconds, for: item)
    }
}

struct PlaybackRoutePicker: UIViewRepresentable {
    let prioritizesVideo: Bool

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = prioritizesVideo
        view.tintColor = .label
        view.activeTintColor = .systemBlue
        let button = view.subviews.compactMap { $0 as? UIButton }.first
        button?.accessibilityLabel = NSLocalizedString("AirPlay çıkışı seç", comment: "")
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

private struct NativePlaybackView: View {
    let url: URL
    let position: Double
    let height: CGFloat
    let save: (Double) -> Void
    @State private var error: String?
    @State private var attempt = 0
    @State private var savedPosition: Double?

    var body: some View {
        NativePlayer(url: url, position: savedPosition ?? position, save: { time in
            savedPosition = time
            save(time)
        }, fail: { error = $0 })
        .id(attempt)
        .frame(height: height)
        .background(.black)
        if let error {
            VStack(alignment: .leading, spacing: 10) {
                Text(error).font(.callout)
                Button("Yeniden dene") {
                    self.error = nil
                    attempt += 1
                }
            }
            .padding(.horizontal)
        }
    }
}

struct NativePlayer: UIViewControllerRepresentable {
    let url: URL
    let position: Double
    let save: (Double) -> Void
    let fail: (String) -> Void
    var didAttach: ((AVPlayer) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(save: save, fail: fail) }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        let player = AVPlayer(url: url)
        player.allowsExternalPlayback = true
        controller.player = player
        controller.videoGravity = .resizeAspect
        // Let AVPlayer activate the session when the user presses Play.
        let isAudio = MediaInput.isAudioURL(url)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: isAudio ? .default : .moviePlayback,
                                                         policy: isAudio ? .longFormAudio : .longFormVideo)
        context.coordinator.attach(player, position: position)
        didAttach?(player)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.detach()
        controller.player = nil
    }

    @MainActor
    final class Coordinator {
        let save: (Double) -> Void
        let fail: (String) -> Void
        private var player: AVPlayer?
        private var observation: NSKeyValueObservation?
        private var durationObservation: NSKeyValueObservation?
        private var clock: Any?
        private var notifications: [NSObjectProtocol] = []
        private var canSave = false
        private var appliedStart = false
        private var lastSaved: Double?

        init(save: @escaping (Double) -> Void, fail: @escaping (String) -> Void) {
            self.save = save
            self.fail = fail
        }

        func attach(_ player: AVPlayer, position: Double) {
            guard let media = player.currentItem else { return }
            self.player = player
            observation = media.observe(\.status, options: [.initial, .new]) { [weak self] media, _ in
                DispatchQueue.main.async {
                    guard let self, self.player?.currentItem === media else { return }
                    switch media.status {
                    case .readyToPlay:
                        self.applyStart(position, to: media)
                    case .failed:
                        self.fail(NSLocalizedString("İçerik açılamadı. Bağlantıyı, dosyayı veya yayın biçimini kontrol et.", comment: ""))
                    default: break
                    }
                }
            }
            durationObservation = media.observe(\.duration, options: [.new]) { [weak self] media, _ in
                DispatchQueue.main.async { self?.applyStart(position, to: media) }
            }
            clock = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 600),
                                                   queue: .main) { [weak self] _ in
                Task { @MainActor in self?.record() }
            }
            let center = NotificationCenter.default
            notifications.append(center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: media,
                                                     queue: .main) { [weak self] _ in
                Task { @MainActor in self?.record() }
            })
            notifications.append(center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: media,
                                                     queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.player != nil else { return }
                    self.fail(NSLocalizedString("Oynatma kesildi. İnternet bağlantını kontrol edip yeniden deneyebilirsin.", comment: ""))
                }
            })
            notifications.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                                     object: nil, queue: .main) { [weak self] note in
                guard let value = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
                      value.uintValue == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in
                    self?.player?.pause()
                    self?.record()
                }
            })
        }

        private func applyStart(_ position: Double, to media: AVPlayerItem) {
            guard !appliedStart, let player, player.currentItem === media,
                  media.status == .readyToPlay else { return }
            let duration = media.duration.seconds
            guard duration.isFinite, duration > 0 else { return }
            appliedStart = true
            guard position.isFinite, position >= 1, position < duration - 1 else {
                canSave = true
                return
            }
            player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) { [weak self] _ in
                Task { @MainActor in self?.canSave = true }
            }
        }

        private func record() {
            guard canSave, let player, let duration = player.currentItem?.duration.seconds,
                  duration.isFinite, duration > 0 else { return } // Live streams have no resume point.
            let time = player.currentTime().seconds
            guard time.isFinite, time >= 0 else { return }
            let value = time >= duration - 0.5 ? 0 : time.rounded(.down)
            guard value != lastSaved else { return }
            lastSaved = value
            save(value)
        }

        func detach() {
            player?.pause()
            record()
            canSave = false
            observation?.invalidate()
            observation = nil
            durationObservation?.invalidate()
            durationObservation = nil
            if let clock { player?.removeTimeObserver(clock) }
            clock = nil
            notifications.forEach { NotificationCenter.default.removeObserver($0) }
            notifications.removeAll()
            player = nil
        }
    }
}
