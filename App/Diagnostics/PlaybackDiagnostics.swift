import AVFAudio
import Combine
import SwiftUI

/// Store fixed event names and optional numeric iOS interruption codes only.
/// Never accept URLs, channel names, titles or error descriptions.
@MainActor
enum PlaybackDiagnostics {
    enum Event: String {
        case carActive = "Araç ekranı açıldı"
        case carReset = "Araç ekranı sıfırlandı"
        case memory = "iOS bellek uyarısı verdi"
        case waitForStream = "Önceki yayının kapanması bekleniyor"
        case webStall = "Video ilerlemedi, ses bağlantısı yeniden deneniyor"
        case webPlayback = "Tarayıcı ses çıkışını aldı"
        case audioLost = "Ses oturumu kesildi"
        case audioError = "Ses çıkışı açılamadı"
        case webLoss = "WebKit sayfa işlemi kapandı"
        case webRetry = "Sayfa yeniden yükleniyor"
        case focused = "Video genişletildi"
        case focusFailed = "Video genişletilemedi"
        case focusEnded = "Sayfaya dönüldü"
        case library = "IPTV açıldı"
        case importing = "Liste okunuyor"
        case saved = "Liste kaydedildi"
        case native = "AVPlayer başlatıldı"
        case vlc = "VLC başlatıldı"
        case playing = "Yayın başladı"
        case streamFailed = "Yayın açılamadı"
        case channelRestored = "IPTV öncesi ses ayarları geri yüklendi"
        case channelRestoreError = "IPTV öncesi ses ayarları geri yüklenemedi"
        case appDeactivated = "Uygulama ses oturumunu kapattı"
        case systemInterrupted = "iOS ses oturumunu kesti"
        case vlcAudioOutput = "VLC ses verisini çıkışa iletti"
        case vlcNoDecodedAudio = "VLC henüz ses verisi çözemedi"
        case vlcNoAudioOutput = "VLC sesi çözdü ancak çıkışa iletemedi"
        case freshYouTube = "YouTube için yeni tarayıcı oturumu açıldı"
        case closingWebVideo = "Önceki web videosu kapatılıyor"
        case webManaged = "IPTV sonrası sesi WebKit yönetiyor"
        case webAdvanced = "Tarayıcıda video ilerledi"
        case webStationary = "Tarayıcıda video ilerlemedi"
        case carRoute = "Ses çıkışı araç ekranına bağlı"
        case otherRoute = "Ses çıkışı araç ekranı dışında"
        case mediaReset = "iOS medya servislerini sıfırladı"
        case cast = "Ekran paylaşımı başladı"
    }

    nonisolated static let key = "carPlayVideo.playbackDiagnostics.v1"
    private static var exitObservers = Set<AnyCancellable>()
    private static var exitTimeout: Task<Void, Never>?

    // Observe only the handoff out of a car channel. Never activate or pause
    // anything here. iOS delivers both notifications on the main queue.
    static func traceChannelExit() {
        guard #available(iOS 27.0, *) else { return }
        endExitTrace()
        let center = NotificationCenter.default
        center.publisher(for: AVAudioSession.didBecomeInactiveNotification, object: AVAudioSession.sharedInstance())
            .sink { note in
                guard let context = note.userInfo?[AVAudioSession.deactivationContextKey]
                    as? AVAudioSession.DeactivationContext else { return }
                switch context.source {
                case .app:
                    record(.appDeactivated)
                case .system:
                    let reason = context.interruptionContext.map { UInt(truncatingIfNeeded: $0.reason.rawValue) }
                    append(.systemInterrupted, reason: reason)
                @unknown default:
                    break
                }
            }.store(in: &exitObservers)
        center.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .sink { _ in record(.mediaReset) }
            .store(in: &exitObservers)
        exitTimeout = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard !Task.isCancelled else { return }
            endExitTrace()
        }
    }

    private static func endExitTrace() {
        exitTimeout?.cancel()
        exitTimeout = nil
        exitObservers.removeAll()
    }

    static func record(_ event: Event) {
        if event == .native || event == .vlc || event == .carReset { endExitTrace() }
        append(event)
        if event == .playing || event == .vlcAudioOutput || event == .vlcNoAudioOutput || event == .vlcNoDecodedAudio {
            let ports = AVAudioSession.sharedInstance().currentRoute.outputs
            if !ports.isEmpty { append(ports.contains { $0.portType == .carAudio } ? .carRoute : .otherRoute) }
        }
    }

    private static func append(_ event: Event, reason: UInt? = nil) {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        let time = Date.now.formatted(date: .omitted, time: .standard)
        let description = NSLocalizedString(event.rawValue, comment: "Playback diagnostic")
        let detail = reason.map { " (\($0))" } ?? ""
        let entry = "\(time)  ·  \(build)  ·  \(description)\(detail)"
        var lines = UserDefaults.standard.string(forKey: key)?.components(separatedBy: "\n") ?? []
        lines.removeAll(where: { $0.isEmpty })
        guard lines.first != entry else { return }
        lines.insert(entry, at: 0)
        UserDefaults.standard.set(lines.prefix(40).joined(separator: "\n"), forKey: key)
    }
}

struct PlaybackDiagnosticsView: View {
    @AppStorage(PlaybackDiagnostics.key) private var events = ""
    var body: some View {
        List {
            Section {
                Text(events.isEmpty ? "Henüz kayıt yok." : events)
                    .font(.footnote.monospacedDigit())
                    .lineSpacing(6)
                    .textSelection(.enabled)
            } header: {
                Text("Saat · Sürüm · Olay")
            } footer: {
                Text("Son 40 olay bu cihazda tutulur. Adres, kanal adı veya ekran görüntüsü kaydedilmez. Beklenmeyen bir kapanmadan önce hangi işlemlerin yapıldığını buradan kontrol edebilirsin.")
            }
            if !events.isEmpty {
                Button("Kayıtları temizle", role: .destructive) { events = "" }
            }
        }
        .navigationTitle("Oynatma tanılama")
        .navigationBarTitleDisplayMode(.inline)
    }
}
