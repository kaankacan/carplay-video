import AVFoundation
import Combine
import SwiftUI
import WebKit

enum VehicleTrialMedia {
    static func url(for test: VehicleTrialCase) -> URL? {
        switch test {
        case .nativeLocal:
            return Bundle.main.url(forResource: "playback-demo", withExtension: "mp4")
        case .webLocal:
            return Bundle.main.url(forResource: "silent-h264", withExtension: "mp4")
        case .remoteMP4:
            return URL(string: "https://media.w3.org/2010/05/sintel/trailer.mp4")
        case .remoteHLS:
            return URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8")
        default:
            return nil
        }
    }

    static var webPage: URL? { Bundle.main.url(forResource: "vehicle-trial-player", withExtension: "html") }

    @MainActor static func makeWebPlayer() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.allowsInlineMediaPlayback = true
        config.allowsAirPlayForMediaPlayback = true
        config.allowsPictureInPictureMediaPlayback = false
        config.mediaTypesRequiringUserActionForPlayback = .all
        return WKWebView(frame: .zero, configuration: config)
    }
}

@MainActor
private final class VehicleTrialMeasurement: ObservableObject {
    @Published private(set) var summary = "Oynat düğmesine dokun."
    weak var player: AVPlayer?
    weak var web: WKWebView?
    var sawParkedCar = false
    private var failure: String?
    private var finished = false

    func fail(_ message: String) {
        failure = message
        sample()
    }

    func sample() {
        guard !finished else { return }
        var value: String
        if let player {
            let time = player.currentTime().seconds
            let position = time.isFinite ? max(0, time) : 0
            let duration = player.currentItem?.duration.seconds
            if let error = player.currentItem?.error as NSError? {
                value = "Hata · \(error.localizedDescription) (\(error.domain) \(error.code))"
            } else if let failure {
                value = failure
            } else if let duration, duration.isFinite, duration > 0, position >= duration - 0.1 {
                value = "Tamamlandı"
            } else {
                switch player.timeControlStatus {
                case .playing: value = "Oynatılıyor"
                case .waitingToPlayAtSpecifiedRate: value = "Yükleniyor"
                default: value = position > 0 ? "Duraklatıldı" : "Oynat düğmesine dokun."
                }
            }
            value += " · Konum \(position.formatted(.number.precision(.fractionLength(1)))) sn"
            if player.isExternalPlaybackActive { value += " · Harici video etkin" }
        } else if let failure {
            value = failure
        } else if let title = web?.title, !title.isEmpty {
            value = title
        } else {
            return
        }
        if value != summary { summary = value }
    }

    func finish() -> String? {
        guard !finished else { return nil }
        sample()
        finished = true
        player?.pause()
        player?.allowsExternalPlayback = false
        player?.replaceCurrentItem(with: nil)
        web?.pauseAllMediaPlayback(completionHandler: nil)
        web?.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        web?.stopLoading()
        return summary
    }
}

struct VehicleTrialPlayerView: View {
    let test: VehicleTrialCase
    var onResult: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var handoff = ParkedBrowserHandoff.shared
    @StateObject private var measurement = VehicleTrialMeasurement()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if handoff.allowsPhoneStart, let url = VehicleTrialMedia.url(for: test) {
                        if test == .webLocal, let page = VehicleTrialMedia.webPage {
                            VehicleTrialWebPlayer(page: page, measurement: measurement)
                                .frame(height: 270)
                        } else if test != .webLocal {
                            NativePlayer(url: url, position: 0, save: { _ in }, fail: measurement.fail,
                                         didAttach: { measurement.player = $0 })
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .background(.black)
                        } else {
                            missingMedia
                        }
                    } else if handoff.allowsPhoneStart {
                        missingMedia
                    }
                    Text(measurement.summary)
                        .monospacedDigit()
                        .accessibilityIdentifier("trial.player.status")
                    HStack {
                        PlaybackRoutePicker(prioritizesVideo: true)
                            .frame(width: 48, height: 48)
                        Text("AirPlay çıkışı").font(.headline)
                    }
                    if test == .remoteMP4 {
                        Text("Sintel fragmanı · © Blender Foundation · durian.blender.org · CC BY 3.0")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle(test.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kapat", action: close)
                        .accessibilityIdentifier("trial.player.close")
                }
            }
        }
        .onAppear {
            guard handoff.allowsPhoneStart else { close(); return }
            NotificationCenter.default.post(name: CarVideoPlayer.phoneWillTakePlayback, object: nil)
            if test == .webLocal {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
            }
        }
        .onReceive(handoff.$carMode) { mode in
            if mode == .parked { measurement.sawParkedCar = true }
            if mode == .audioOnly || mode == .undecided || (mode == nil && measurement.sawParkedCar) { close() }
        }
        .onReceive(NotificationCenter.default.publisher(for: CarVideoPlayer.willTakePlayback)) { _ in close() }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in measurement.sample() }
        .onDisappear(perform: reportAndStop)
    }

    private var missingMedia: some View {
        ContentUnavailableView("Test dosyası bulunamadı", systemImage: "film")
            .onAppear { measurement.fail("Test dosyası bulunamadı.") }
    }

    private func close() {
        reportAndStop()
        dismiss()
    }

    private func reportAndStop() {
        if let result = measurement.finish() { onResult(result) }
    }
}

private struct VehicleTrialWebPlayer: UIViewRepresentable {
    let page: URL
    let measurement: VehicleTrialMeasurement

    func makeCoordinator() -> Coordinator { Coordinator(page: page, fail: measurement.fail) }

    func makeUIView(context: Context) -> WKWebView {
        let view = VehicleTrialMedia.makeWebPlayer()
        measurement.web = view
        view.navigationDelegate = context.coordinator
        view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.pauseAllMediaPlayback(completionHandler: nil)
        view.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        view.navigationDelegate = nil
        view.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let page: URL
        let fail: (String) -> Void

        init(page: URL, fail: @escaping (String) -> Void) { self.page = page; self.fail = fail }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.standardizedFileURL == page.standardizedFileURL ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(error.localizedDescription)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(error.localizedDescription)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail("Web oynatıcı kapandı.") }
    }
}
