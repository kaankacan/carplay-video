#if canImport(ScreenCaptureKit)
import CoreImage
import CoreMedia
import CoreVideo
import ImageIO
import ScreenCaptureKit
import UIKit

// iOS 27's system picker replaces the old ReplayKit broadcast extension.
// https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
@available(iOS 27.0, *)
@MainActor
final class ScreenCastCaptureDriver: NSObject, ScreenCastDriving, SCContentSharingPickerObserver, SCStreamDelegate {
    private weak var session: ScreenCastSession?
    private let token: UUID
    private var stream: SCStream?
    private var sink: ScreenCastFrameSink?
    private var timer: Timer?
    private var generation = 0
    private var active = true
    private var didChooseContent = false
    private let captureQueue = DispatchQueue(label: "app.carplayvideo.screen-capture", qos: .userInitiated)

    init(session: ScreenCastSession, token: UUID) {
        self.session = session
        self.token = token
        super.init()
    }

    func present() {
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        // This feature mirrors the display, not the camera or microphone.
        configuration.showsMicrophoneControl = false
        configuration.showsCameraControl = false
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func stop() {
        guard active else { return }
        active = false
        if didChooseContent { UIDevice.current.endGeneratingDeviceOrientationNotifications() }
        generation += 1
        timer?.invalidate()
        timer = nil
        sink?.invalidate()
        sink = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        let old = stream
        stream = nil
        if let old { Task { try? await old.stopCapture() } }
    }

    private func configure(_ filter: SCContentFilter) {
        guard active else { return }
        if !didChooseContent {
            // UIKit may otherwise return .unknown throughout a cast. Balance the
            // single subscription even if the picker replaces its source.
            didChooseContent = true
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        }
        generation += 1
        let request = generation
        timer?.invalidate()
        timer = nil
        sink?.invalidate()
        sink = nil
        let old = stream
        stream = nil
        session?.update(.starting, token: token)
        Task { [weak self] in
            if let old { try? await old.stopCapture() }
            guard let self, self.active, self.generation == request else { return }
            let configuration = SCStreamConfiguration()
            // iOS owns frame pacing, queue depth and pixel format. The sink below
            // limits image conversion to 15 fps and retains only the latest frame.
            // Use source dimensions across rotation. The frame sink limits output to 1280 pixels.
            // The source app already sends audio through the connected CarPlay route.
            // Capturing and replaying it on this same phone would duplicate sound.
            configuration.capturesAudio = false
            let output = ScreenCastFrameSink(queue: self.captureQueue)
            let capture = SCStream(filter: filter, configuration: configuration, delegate: self)
            do {
                try capture.addStreamOutput(output, type: .screen, sampleHandlerQueue: self.captureQueue)
                self.stream = capture
                self.sink = output
                let timer = Timer(timeInterval: 1.0 / 15.0, repeats: true) { [weak self, weak output] _ in
                    Task { @MainActor in
                        guard let self, self.active, self.generation == request, let output,
                              let event = output.latest.take() else { return }
                        switch event {
                        case .frame(let frame): self.session?.receive(frame, token: self.token)
                        case .paused: self.session?.update(.paused, token: self.token)
                        case .stopped: self.session?.finish(token: self.token)
                        }
                    }
                }
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
                try await capture.startCapture()
                guard self.active, self.generation == request else {
                    try? await capture.stopCapture()
                    return
                }
            } catch {
                guard self.active, self.generation == request else { return }
                self.session?.finish(token: self.token, message: Self.failureMessage(error))
            }
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker,
                                          didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor [weak self] in self?.configure(filter) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in
            // Cancelling an initial picker ends the request; cancelling a later
            // picker must not stop an accepted stream, even while it is starting.
            guard let self, self.active, !self.didChooseContent, stream == nil,
                  self.stream == nil else { return }
            self.session?.finish(token: self.token)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.active else { return }
            self.session?.finish(token: self.token, message: Self.failureMessage(error))
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self, self.active, self.stream === stream else { return }
            // The system stop control is a normal end to a sharing session.
            let nativeError = error as NSError
            let stopped = nativeError.domain == SCStreamErrorDomain && nativeError.code == SCStreamError.Code.userStopped.rawValue
            self.session?.finish(token: self.token,
                message: stopped ? nil : String(localized: "Ekran paylaşımı kesildi. iPhone’dan yeniden başlatabilirsin."))
        }
    }

    private static func failureMessage(_ error: Error) -> String {
        let error = error as NSError
        if error.domain == SCStreamErrorDomain, error.code == SCStreamError.Code.userDeclined.rawValue {
            return String(localized: "Ekran paylaşımı izni verilmedi. Paylaşmak istersen iPhone’daki düğmeden yeniden başlat.")
        }
        return String(localized: "Ekran paylaşımı başlatılamadı. iPhone’dan yeniden deneyebilirsin.")
    }
}

@available(iOS 27.0, *)
enum ScreenCastOrientation {
    // Individual sample attachments and attachments on the CMSampleBuffer
    // itself use different APIs. Resolve one EXIF orientation, never compose them.
    static func read(from sample: CMSampleBuffer) -> CGImagePropertyOrientation? {
        let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        if let orientation = decode(info?.first?[.videoOrientation]) { return orientation }
        let key = SCStreamFrameInfo.videoOrientation.rawValue as CFString
        if let orientation = decode(CMGetAttachment(sample, key: key, attachmentModeOut: nil)) {
            return orientation
        }
        return decode(CMGetAttachment(sample, key: kCGImagePropertyOrientation, attachmentModeOut: nil))
    }

    private static func decode(_ value: Any?) -> CGImagePropertyOrientation? {
        if let orientation = value as? CGImagePropertyOrientation { return orientation }
        guard let raw = value as? NSNumber, (1...8).contains(raw.intValue) else { return nil }
        return CGImagePropertyOrientation(rawValue: raw.uint32Value)
    }
}

@available(iOS 27.0, *)
private final class ScreenCastFrameSink: NSObject, SCStreamOutput, @unchecked Sendable {
    enum Event { case frame(ScreenCastFrame), paused, stopped }
    let latest = CastLatestValue<Event>()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var probe = ScreenCastMovieProbe()
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var active = true
    private var frames = CastFrameThrottle<CMSampleBuffer>()
    private var scheduledDrain: DispatchWorkItem?
    private var drainGeneration = 0

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
    }

    func invalidate() {
        lock.lock()
        active = false
        drainGeneration += 1
        scheduledDrain?.cancel()
        scheduledDrain = nil
        frames.clear()
        latest.clear()
        lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, CMSampleBufferIsValid(sampleBuffer) else { return }
        lock.lock()
        let enabled = active
        lock.unlock()
        guard enabled else { return }
        autoreleasepool {
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]]
            let metadata = attachments?.first ?? [:]
            let status = (metadata[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:))
            switch status {
            case .some(.blank), .some(.suspended): publishState(.paused); return
            case .some(.stopped): publishState(.stopped); return
            case .some(.idle): return // A previously scheduled final frame still drains.
            default: break
            }
            guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }
            lock.lock()
            if active {
                // A strong sample reference keeps its pixel buffer valid after the
                // callback returns. Replacing this one slot releases the old sample;
                // queued work captures only self weakly, never individual samples.
                frames.replace(with: sampleBuffer)
                scheduleDrainIfNeeded()
            }
            lock.unlock()
        }
    }

    // Called with lock held. All callbacks and drains use the same serial queue.
    private func scheduleDrainIfNeeded() {
        guard scheduledDrain == nil,
              let delay = frames.delay(at: ProcessInfo.processInfo.systemUptime) else { return }
        drainGeneration += 1
        let generation = drainGeneration
        let work = DispatchWorkItem { [weak self] in self?.drain(generation: generation) }
        scheduledDrain = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func drain(generation: Int) {
        lock.lock()
        guard generation == drainGeneration else { lock.unlock(); return }
        scheduledDrain = nil
        guard active else { lock.unlock(); return }
        let sample = frames.takeIfDue(at: ProcessInfo.processInfo.systemUptime)
        if sample == nil { scheduleDrainIfNeeded() }
        lock.unlock()
        guard let sample else { return }
        autoreleasepool {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
            var image = CIImage(cvPixelBuffer: buffer)
            if let orientation = ScreenCastOrientation.read(from: sample) {
                image = image.oriented(orientation)
            }
            let size = image.extent.size
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
            let ratio = min(1, 1280 / max(size.width, size.height))
            if ratio < 1 { image = image.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio)) }
            guard let rendered = context.createCGImage(image, from: image.extent) else { return }
            let bars = probe.detect(in: image, context: context, now: ProcessInfo.processInfo.systemUptime)
            publish(.frame(ScreenCastFrame(image: UIImage(cgImage: rendered), hasMovieBars: bars)))
        }
    }

    private func publishState(_ event: Event) {
        probe = ScreenCastMovieProbe()
        lock.lock()
        drainGeneration += 1
        scheduledDrain?.cancel()
        scheduledDrain = nil
        frames.clear()
        if active { latest.replace(with: event) }
        lock.unlock()
    }

    private func publish(_ event: Event) {
        lock.lock()
        if active { latest.replace(with: event) }
        lock.unlock()
    }
}
#endif
