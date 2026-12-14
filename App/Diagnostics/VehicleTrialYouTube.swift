import Foundation
import WebKit

enum VehicleTrialYouTube {
    static let watchURL = URL(string: "https://m.youtube.com/watch?v=jNQXAC9IVRw")!
    static let embedURL = URL(string: "https://www.youtube.com/embed/jNQXAC9IVRw?playsinline=1")!

    static func request(for url: URL, bundleID: String? = Bundle.main.bundleIdentifier) -> URLRequest {
        var request = URLRequest(url: url)
        if url == embedURL, let id = bundleID?.lowercased(), !id.isEmpty {
            // YouTube identifies direct embedded-player requests by the registered iOS bundle ID.
            request.setValue("https://" + id + "/", forHTTPHeaderField: "Referer")
        }
        return request
    }

    @MainActor
    static func observe(_ trial: VehicleTrialCase, tab: BrowserTab) async {
        guard trial == .youTube || trial == .youTubeEmbed else { return }
        let store = VehicleTrialStore.shared
        store.update(trial) { $0.measurement = "YouTube test sayfası açılıyor." }
        // Read media state only on the selected test's fixed watch or embed page.
        let script = """
        (() => {
            const url = new URL(location.href);
            if (!['m.youtube.com', 'www.youtube.com', 'youtube.com'].includes(url.hostname)) return null;
            const watch = url.pathname === '/watch' && url.searchParams.get('v') === 'jNQXAC9IVRw';
            const embed = url.pathname === '/embed/jNQXAC9IVRw';
            if (!(\(trial == .youTube ? "watch" : "embed"))) return null;
            if (document.querySelector('.ad-showing')) return 'YouTube reklam gösteriyor.';
            const v = document.querySelector('video');
            if (!v) return 'Sayfa açık. Video öğesi henüz bulunamadı.';
            const sec = value => Number.isFinite(value) ? value.toFixed(1) : '?';
            const end = v.buffered.length ? v.buffered.end(v.buffered.length - 1) : 0;
            let state = 'Konum ' + sec(v.currentTime) + ' sn, tampon sonu ' + sec(end) +
                        ' sn, video ' + v.videoWidth + '×' + v.videoHeight;
            if (v.error) state += ', medya hatası ' + v.error.code;
            else if (v.ended) state += ', sona erdi';
            else if (v.paused) state += ', duraklatıldı';
            else if (v.readyState < 3) state += ', veri bekleniyor';
            if (v.webkitCurrentPlaybackTargetIsWireless === true) state += ', kablosuz çıkış etkin';
            return state + '.';
        })()
        """
        while !Task.isCancelled {
            if tab.errorMessage != nil, tab.url == (trial == .youTube ? watchURL : embedURL) {
                store.update(trial) { $0.measurement = "YouTube test sayfası yüklenemedi." }
                return
            }
            if let host = tab.webView.url?.host?.lowercased(),
               ["m.youtube.com", "www.youtube.com", "youtube.com"].contains(host),
               let value = try? await tab.webView.evaluateJavaScript(script), let sample = value as? String,
               !Task.isCancelled {
                store.update(trial) { $0.measurement = sample }
            }
            do { try await Task.sleep(for: .seconds(2)) }
            catch { return }
        }
    }
}
