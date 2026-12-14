import Combine
import UIKit

struct ScreenCastFrame {
    let image: UIImage
    let hasMovieBars: Bool
}

@MainActor
protocol ScreenCastDriving: AnyObject {
    func present()
    func stop()
}

@MainActor
final class ScreenCastSession: ObservableObject {
    static let shared = ScreenCastSession()
    static let willStart = Notification.Name("CarPlayVideoScreenCastWillStart")

    @Published private(set) var phase: CastPhase
    // The phone observes phase changes only. Publishing every video frame to
    // SwiftUI caused the entire sharing form to render up to 15 times a second.
    private let frames = CurrentValueSubject<ScreenCastFrame?, Never>(nil)
    var images: AnyPublisher<ScreenCastFrame?, Never> { frames.eraseToAnyPublisher() }
    private var lastFrame: ContinuousClock.Instant?
    var hasLiveFrame: Bool {
        guard phase == .sharing, let lastFrame else { return false }
        return lastFrame.duration(to: .now) < .seconds(3)
    }
    private var state = CastSessionState()
    private var driver: ScreenCastDriving?

    static var isSupported: Bool {
#if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) { return true }
#endif
        return false
    }

    init() { phase = Self.isSupported ? .ready : .unavailable }

    var statusText: String {
        switch phase {
        case .ready: return String(localized: "Telefon ekranını araçta göster")
        case .choosing: return String(localized: "iPhone’da ekran paylaşımını onayla")
        case .starting: return String(localized: "Ekran paylaşımı başlıyor…")
        case .sharing: return String(localized: "Ekran paylaşılıyor")
        case .paused: return String(localized: "Ekran paylaşımı duraklatıldı")
        case .unavailable: return String(localized: "Ekran paylaşımı için iOS 27 veya üzeri gerekiyor.")
        case .failed(let message): return message
        }
    }

    func startFromPhone() {
        guard Self.isSupported, !phase.isRunning, phase != .choosing else { return }
        stop()
        // Observers may replace an old car child controller, whose removal stops
        // its session. Finish that synchronous teardown before owning a new token.
        NotificationCenter.default.post(name: Self.willStart, object: nil)
        let token = state.begin()
        phase = state.phase
#if canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) {
            let capture = ScreenCastCaptureDriver(session: self, token: token)
            driver = capture
            capture.present()
        }
#endif
    }

    func stop() {
        state.stop(phase: Self.isSupported ? .ready : .unavailable)
        phase = state.phase
        frames.send(nil)
        let old = driver
        driver = nil
        old?.stop()
    }

    func receive(_ frame: ScreenCastFrame, token: UUID) {
        guard state.accepts(token) else { return }
        lastFrame = .now
        frames.send(frame)
        if phase != .sharing, state.update(.sharing, for: token) {
            phase = state.phase
            PlaybackDiagnostics.record(.cast)
        }
    }

    func update(_ phase: CastPhase, token: UUID) {
        guard state.update(phase, for: token) else { return }
        self.phase = phase
        if phase == .paused { frames.send(nil) }
    }

    func finish(token: UUID, message: String? = nil) {
        guard state.accepts(token) else { return }
        stop()
        if let message {
            state.stop(phase: .failed(message))
            phase = state.phase
        }
    }
}
