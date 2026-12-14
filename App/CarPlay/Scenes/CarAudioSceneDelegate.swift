import CarPlay
import Combine
import CoreMedia
import MediaPlayer
import UIKit

enum CarSessionMode {
    case undecided, parked, audioOnly
}

@MainActor
class CarAudioSceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPSessionConfigurationDelegate {
    private(set) var mode: CarSessionMode = .undecided
    private var sessionSupportsVideo = false
    private var configuration: CPSessionConfiguration?
    private var controller: CPInterfaceController?
    private var libraryUpdates: AnyCancellable?
    private weak var libraryList: CPListTemplate?
    private weak var feedbackRow: CPListItem?
    private var latestVehicleTrial: VehicleTrialCase?
    private let player = CarVideoPlayer()
    private lazy var browser = CarBrowser(
        mode: { [weak self] in self?.mode ?? .undecided },
        supportsVideo: { [weak self] in self?.vehicleSupportsVideo ?? false }
    )

    private var vehicleSupportsVideo: Bool {
        if #available(iOS 27.0, *), let configuration { return configuration.supportsVideoPlayback }
        return sessionSupportsVideo
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        controller = interfaceController
        configuration = CPSessionConfiguration(delegate: self)
        browser.attachBrowser(controller: interfaceController, player: player)
        MediaLibrary.shared.drainInbox()
        beginSession(videoSupported: vehicleSupportsVideo)
        libraryUpdates = MediaLibrary.shared.$items.dropFirst().sink { [weak self] items in
            guard let self, let list = self.libraryList, self.mode != .undecided else { return }
            list.updateSections(self.homeSections(items: items, videoSupported: self.vehicleSupportsVideo))
        }
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController) {
        endSession()
    }

    func beginSession(videoSupported: Bool) {
        latestVehicleTrial = nil
        sessionSupportsVideo = videoSupported
        selectMode(.undecided)
    }

    func endSession() {
        mode = .undecided
        sessionSupportsVideo = false
        browser.disconnect()
        libraryUpdates = nil
        libraryList = nil
        feedbackRow = nil
        latestVehicleTrial = nil
        player.stop()
        controller = nil
        configuration = nil
    }

    func allowsVideo(videoSupported: Bool) -> Bool { mode == .parked && videoSupported }

    func selectMode(_ selection: CarSessionMode) {
        mode = selection
        browser.cancelBrowserActions()
        if !allowsVideo(videoSupported: vehicleSupportsVideo) { player.switchToAudioOnly() }
        guard let controller else { return }
        browser.updatePhoneHandoffMode(mode)
        let root = makeRootTemplate(videoSupported: vehicleSupportsVideo)
        libraryList = mode == .undecided ? nil : root
        controller.setRootTemplate(root, animated: false, completion: nil)
    }

    func makeRootTemplate(videoSupported: Bool) -> CPListTemplate {
        if mode == .undecided {
            let parked = CPListItem(text: "Evet, park halindeyim", detailText: nil)
            parked.handler = { [weak self] _, done in
                if self?.mode == .undecided { self?.selectMode(.parked) }
                done()
            }
            let audio = CPListItem(text: "Hayır, yalnızca ses", detailText: nil)
            audio.handler = { [weak self] _, done in
                if self?.mode == .undecided { self?.selectMode(.audioOnly) }
                done()
            }
            return CPListTemplate(title: "Araç park halinde mi?", sections: [CPListSection(items: [parked, audio])])
        }

        let root = CPListTemplate(title: mode == .parked ? "CarPlayVideo" : "Ses arşivim",
                                  sections: homeSections(items: MediaLibrary.shared.items, videoSupported: videoSupported))
        root.trailingNavigationBarButtons = [CPBarButton(title: "Modu değiştir") { [weak self] _ in
            self?.selectMode(.undecided)
        }]
        return root
    }

    private func homeSections(items: [MediaItem], videoSupported: Bool) -> [CPListSection] {
        var entries: [CPListItem] = []
        if mode == .parked {
            entries.append(browser.makeBrowserRow())
            entries.append(browser.makeYouTubeMenuRow())
        }
        if allowsVideo(videoSupported: videoSupported) {
            let tests = CPListItem(text: "Araçta video testleri", detailText: "Yerel klip, MP4 ve HLS")
            tests.handler = { [weak self] _, done in
                defer { done() }
                guard let self, self.allowsVideo(videoSupported: self.vehicleSupportsVideo) else { return }
                self.controller?.pushTemplate(self.makeVehicleTests(), animated: true, completion: nil)
            }
            entries.append(tests)
        } else if let clip = VehicleTrialMedia.url(for: .nativeLocal) {
            entries.append(mediaRow(title: "Araçta ses testi", detail: "Yerel klibin sesi", url: clip, video: false, trial: .audioOnly))
        }
        return [CPListSection(items: entries)] + librarySections(items: items, library: .shared,
            videoSupported: videoSupported, reservedRows: entries.count)
    }

    func makeVehicleTests() -> CPListTemplate {
        guard allowsVideo(videoSupported: vehicleSupportsVideo) else {
            return CPListTemplate(title: "Araçta video testleri", sections: [])
        }
        let sources: [(VehicleTrialCase, VehicleTrialCase)] = [(.nativeLocal, .carLocal), (.remoteMP4, .carMP4), (.remoteHLS, .carHLS)]
        let rows = sources.compactMap { (source, trial) -> CPListItem? in
            guard let url = VehicleTrialMedia.url(for: source) else { return nil }
            return mediaRow(title: trial.title, detail: nil, url: url, video: true, trial: trial)
        }
        let feedback = CPListItem(text: "Sonucu kaydet", detailText: latestVehicleTrial?.title ?? "Önce bir video seç")
        feedback.isEnabled = latestVehicleTrial != nil
        feedback.handler = { [weak self] _, done in
            defer { done() }
            guard let self, self.allowsVideo(videoSupported: self.vehicleSupportsVideo), let trial = self.latestVehicleTrial else { return }
            self.controller?.pushTemplate(self.makeFeedbackTemplate(for: trial, store: .shared), animated: true, completion: nil)
        }
        feedbackRow = feedback
        return CPListTemplate(title: "Araçta video testleri", sections: [CPListSection(items: rows), CPListSection(items: [feedback])])
    }

    func makeFeedbackTemplate(for trial: VehicleTrialCase, store: VehicleTrialStore) -> CPListTemplate {
        let choices: [(String, VehicleTrialDisplay, VehicleTrialSound, VehicleTrialProblem)] = [
            ("Araçta görüntü ve ses var", .car, .car, .none),
            ("Görüntü yok, ses araçta", .none, .car, .unrecorded),
            ("Görüntü araçta, ses yok", .car, .none, .unrecorded),
            ("Oynatma ilerlemedi", .unrecorded, .unrecorded, .stalled)
        ]
        let rows = choices.map { title, display, sound, problem in
            let row = CPListItem(text: title, detailText: nil)
            row.handler = { [weak self] _, done in
                defer { done() }
                guard let self, self.allowsVideo(videoSupported: self.vehicleSupportsVideo) else { return }
                store.update(trial) {
                    $0.display = display
                    $0.sound = sound
                    $0.problem = problem
                }
                self.feedbackRow?.setDetailText(trial.title + " · kaydedildi")
                self.controller?.popTemplate(animated: true, completion: nil)
            }
            return row
        }
        return CPListTemplate(title: trial.title, sections: [CPListSection(items: rows)])
    }

    func librarySections(items: [MediaItem], library: MediaLibrary, videoSupported: Bool, reservedRows: Int = 1) -> [CPListSection] {
        guard mode != .undecided else { return [] }
        let canShowVideo = allowsVideo(videoSupported: videoSupported)
        let limit = max(0, CPListTemplate.maximumItemCount - reservedRows)
        var audio: [CPListItem] = []
        var movies: [CPListItem] = []
        for item in items where item.kind != .youtube {
            guard let url = library.url(for: item) else { continue }
            if item.isAudio, audio.count < limit {
                audio.append(mediaRow(title: item.title, detail: url.host, url: url, video: false))
            } else if !item.isAudio, movies.count < limit,
                      url.isFileURL || ["mp4", "m3u8"].contains(url.pathExtension.lowercased()) {
                movies.append(mediaRow(title: item.title, detail: url.host, url: url, video: canShowVideo))
            }
            if audio.count == limit && movies.count == limit { break }
        }
        if audio.isEmpty, let sample = Bundle.main.url(forResource: "audio-test-tone", withExtension: "m4a") {
            audio.append(mediaRow(title: "Ses test tonu", detail: "CarPlayVideo", url: sample, video: false))
        }
        if movies.isEmpty, canShowVideo || reservedRows == 1,
           let clip = Bundle.main.url(forResource: "playback-demo", withExtension: "mp4") {
            movies.append(mediaRow(title: canShowVideo ? "Görüntü ve ses testi" : "Klibin sesini dinle",
                                   detail: "8 saniye", url: clip, video: canShowVideo,
                                   duration: CMTime(seconds: 8, preferredTimescale: 600)))
        }
        let audioCount = min(audio.count, max(limit - limit / 2, limit - movies.count))
        return [
            CPListSection(items: Array(audio.prefix(audioCount)), header: "Ses", sectionIndexTitle: nil),
            CPListSection(items: Array(movies.prefix(limit - audioCount)),
                          header: canShowVideo ? "Videolar" : "Videoların sesi", sectionIndexTitle: nil)
        ].filter { !$0.items.isEmpty }
    }

    private func mediaRow(title: String, detail: String?, url: URL, video: Bool, duration: CMTime = .zero,
                          trial: VehicleTrialCase? = nil) -> CPListItem {
        let row = CPListItem(text: title, detailText: detail, image: UIImage(systemName: video ? "film" : "music.note"))
        if #available(iOS 27.0, *) {
            row.playbackConfiguration = CPPlaybackConfiguration(preferredPresentation: video ? .video : .audio,
                                                               playbackAction: .play, elapsedTime: .zero, duration: duration)
        }
        row.handler = { [weak self] _, done in
            defer { done() }
            guard let self, let controller = self.controller, self.mode != .undecided,
                  !video || self.allowsVideo(videoSupported: self.vehicleSupportsVideo) else { return }
            if let trial {
                if video {
                    self.latestVehicleTrial = trial
                    self.feedbackRow?.setDetailText(trial.title)
                    self.feedbackRow?.isEnabled = true
                }
                VehicleTrialStore.shared.update(trial) { $0.measurement = "Araç ekranından seçildi. Süre ilerlemesi henüz ölçülmedi." }
            }
            let started = self.player.play(url: url, title: title, mediaType: video ? .video : .audio) { [weak self] message in
                if let trial { VehicleTrialStore.shared.update(trial) { $0.measurement += " Hata: " + message } }
                self?.showError(message)
            }
            if started, let trial {
                self.player.observeTrialProgress { seconds, external in
                    VehicleTrialStore.shared.update(trial) {
                        $0.measurement = "Oynatıcı konumu \(seconds) sn. " + (external ? "Harici video çıkışı etkin." : "Harici video çıkışı bildirilmedi.")
                    }
                }
            }
            if #unavailable(iOS 27.0), started, !video, controller.topTemplate !== CPNowPlayingTemplate.shared {
                controller.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
            }
        }
        return row
    }

    private func showError(_ message: String) {
        guard let controller, controller.presentedTemplate == nil else { return }
        let dismiss = CPAlertAction(title: "Tamam", style: .default) { [weak controller] _ in
            controller?.dismissTemplate(animated: true, completion: nil)
        }
        controller.presentTemplate(CPAlertTemplate(titleVariants: [message], actions: [dismiss]),
                                   animated: true, completion: nil)
    }
}
