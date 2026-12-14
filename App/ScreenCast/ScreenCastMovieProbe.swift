import CoreGraphics
import CoreImage
import Foundation
import ImageIO

// Runs on the capture queue. No full-frame readback, image history or screen
// recording. Two matching samples prevent a single transition from rotating UI.
struct ScreenCastMovieProbe {
    private var previousSize: CGSize = .zero
    private var nextCheck: TimeInterval = 0
    private var candidate = false
    private var detected = false

    mutating func detect(in image: CIImage, context: CIContext, now: TimeInterval) -> Bool {
        let size = image.extent.size
        if size != previousSize {
            previousSize = size
            nextCheck = 0
            candidate = false
            detected = false
        }
        guard now >= nextCheck else { return detected }
        nextCheck = now + 0.35
        let aspect = max(size.width, size.height) / min(size.width, size.height)
        guard CastMovieProbe.supports(aspect) else { return false }

        let source = size.width > size.height ? image : image.oriented(.left)
        let width = CastMovieProbe.width, height = CastMovieProbe.height
        let scale = CGAffineTransform(scaleX: CGFloat(width) / source.extent.width,
                                      y: CGFloat(height) / source.extent.height)
        let strip = source.transformed(by: scale)
        var pixels = [UInt8](repeating: 0, count: CastMovieProbe.byteCount)
        pixels.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            context.render(strip, toBitmap: base, rowBytes: width * 4,
                           bounds: CGRect(origin: strip.extent.origin,
                                          size: CGSize(width: CGFloat(width), height: CGFloat(height))),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        let match = CastMovieProbe.hasBars(pixels, aspect: aspect)
        if match == candidate { detected = match }
        candidate = match
        return detected
    }
}
