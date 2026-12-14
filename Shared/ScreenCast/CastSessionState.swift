import Foundation

public enum CastPhase: Equatable, Sendable {
    case ready, choosing, starting, sharing, paused
    case unavailable, failed(String)

    public var isRunning: Bool {
        switch self {
        case .starting, .sharing, .paused: return true
        default: return false
        }
    }
}

/// Physical camera position. With the camera at left, the portrait pixel
/// grid needs a left quarter turn.
public enum CastCameraSide: Int, Sendable {
    case left = 1, right = 3
}

/// Computes display size and orientation from frames after capture metadata
/// has been applied. Manual orientation overrides survive changes of frames.
public struct CastPresentation: Equatable, Sendable {
    public init() {}

    public private(set) var hasFrame = false
    public private(set) var fullscreen = false
    public private(set) var fillsLandscape = true
    private var landscapeSource = false
    private var cameraSide: CastCameraSide?
    private var portraitOverride: Int?
    private var landscapeOverride: Int?
    private var movieScale: CGFloat = 1

    private var automaticTurns: Int {
        // Trust frames already normalized to landscape by ScreenCaptureKit.
        // Symmetric movie bars identify the axis, but can't tell left from right.
        guard !landscapeSource && movieScale > 1 else { return 0 }
        return (cameraSide ?? .left).rawValue
    }

    // Lock the user's actual angle, not a delta from a possibly late sensor hint.
    // Visiting the phone's portrait UI must not turn that UI upside down.
    private var manualTurns: Int? {
        get { landscapeSource ? landscapeOverride : portraitOverride }
        set {
            if landscapeSource { landscapeOverride = newValue }
            else { portraitOverride = newValue }
        }
    }

    public var leftTurns: Int { manualTurns ?? automaticTurns }
    public var isManual: Bool { manualTurns != nil }
    public var isLandscape: Bool { hasFrame && (landscapeSource != (leftTurns % 2 == 1)) }
    public var stretch: Bool { hasFrame && fullscreen && isLandscape && fillsLandscape }

    public mutating func updateCameraSide(_ side: CastCameraSide?) {
        // Unknown, face-up and face-down values must not force a 180° reversal.
        if let side { cameraSide = side }
    }

    public mutating func receive(width: CGFloat, height: CGFloat, hasMovieBars: Bool = false) {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return }
        if !hasFrame { fullscreen = true }
        hasFrame = true
        landscapeSource = width > height
        let ratio = max(width, height) / min(width, height)
        movieScale = hasMovieBars && CastMovieProbe.supports(ratio) ? ratio / CastMovieProbe.movieAspect : 1
    }

    // Rotating an image view without swapping its bounds leaves a narrow column.
    // The parent clips only confirmed black bars and only in landscape fill mode.
    public func imageBounds(in viewport: CGSize) -> CGSize {
        let size = CGSize(width: viewport.width * (stretch ? movieScale : 1), height: viewport.height)
        return leftTurns % 2 == 1 ? CGSize(width: size.height, height: size.width) : size
    }

    public mutating func rotateLeft() {
        guard hasFrame else { return }
        manualTurns = (leftTurns + 1) % 4
    }
    public mutating func rotateHalfTurn() {
        guard hasFrame else { return }
        manualTurns = (leftTurns + 2) % 4
    }
    public mutating func resetOrientation() {
        landscapeOverride = nil
        portraitOverride = nil
    }
    public mutating func toggleFullscreen() { if hasFrame { fullscreen.toggle() } }
    public mutating func toggleSizing() { fillsLandscape.toggle() }
}

// Probe a tiny low-resolution strip across the phone's long axis. Require black
// on both sides and actual picture immediately inside both 16:9 boundaries.
// A black fade, one-sided background, or a tall screen alone is not a signal.
enum CastMovieProbe {
    static let movieAspect: CGFloat = 16 / 9
    static let width = 128
    static let height = 12
    static let byteCount = width * height * 4

    static func supports(_ aspect: CGFloat) -> Bool { (1.95...2.45).contains(aspect) }

    static func hasBars(_ rgba: [UInt8], aspect: CGFloat) -> Bool {
        guard rgba.count == byteCount, supports(aspect) else { return false }
        let edge = Int((CGFloat(width) * (1 - movieAspect / aspect) / 2).rounded())
        for side in [false, true] {
            var activeRows = 0
            var overlayRows = 0
            for row in 0..<height {
                func bright(_ column: Int, threshold: UInt8) -> Bool {
                    let x = side ? width - 1 - column : column
                    let i = (row * width + x) * 4
                    return max(rgba[i], rgba[i + 1], rgba[i + 2]) > threshold
                }
                // A small system indicator can occupy the otherwise black margin.
                if (1..<(edge - 1)).contains(where: { bright($0, threshold: 18) }) {
                    overlayRows += 1
                    if overlayRows > 2 { return false }
                }
                if bright(edge + 1, threshold: 32) || bright(edge + 2, threshold: 32) { activeRows += 1 }
            }
            if activeRows < 4 { return false }
        }
        return true
    }
}

/// Each capture gets a fresh token. Late callbacks from an earlier session
/// cannot change the active session.
public struct CastSessionState: Sendable {
    public init() {}

    public private(set) var token: UUID?
    public private(set) var phase: CastPhase = .ready

    public mutating func begin() -> UUID {
        let next = UUID()
        token = next
        phase = .choosing
        return next
    }

    @discardableResult
    public mutating func update(_ phase: CastPhase, for token: UUID) -> Bool {
        guard self.token == token else { return false }
        self.phase = phase
        return true
    }

    public mutating func stop(phase: CastPhase = .ready) {
        token = nil
        self.phase = phase
    }

    public func accepts(_ token: UUID) -> Bool { self.token == token }
}

// One retained value, regardless of producer/consumer speed. Older screen frames
// are replaced rather than queued; no screenshots are written to disk.
final class CastLatestValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?

    func replace(with value: Value) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func take() -> Value? {
        lock.lock()
        defer { lock.unlock() }
        let result = value
        value = nil
        return result
    }

    func clear() {
        lock.lock()
        value = nil
        lock.unlock()
    }
}

// The owner serializes access. Keep the newest source frame until its render
// deadline, including when no more frames arrive after this one (static content).
struct CastFrameThrottle<Value> {
    private let interval: TimeInterval = 1.0 / 15.0
    private var lastRenderedAt: TimeInterval?
    private var pending: Value?

    mutating func replace(with value: Value) { pending = value }

    func delay(at now: TimeInterval) -> TimeInterval? {
        guard pending != nil else { return nil }
        guard let lastRenderedAt else { return 0 }
        return max(0, lastRenderedAt + interval - now)
    }

    mutating func takeIfDue(at now: TimeInterval) -> Value? {
        guard delay(at: now) == 0 else { return nil }
        let result = pending
        pending = nil
        lastRenderedAt = now
        return result
    }

    mutating func clear() { pending = nil }
}
