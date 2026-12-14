import CoreImage
import UIKit
import XCTest
@testable import CarPlayVideo

final class ScreenCastStateTests: XCTestCase {
    func testCaptureMovieBarsRequireTwoMatchingSidesAndStayInsideTheFrame() {
        let width = CastMovieProbe.width
        let height = CastMovieProbe.height
        let aspect: CGFloat = 390 / 180
        var pixels = [UInt8](repeating: 0, count: CastMovieProbe.byteCount)
        XCTAssertFalse(CastMovieProbe.hasBars(pixels, aspect: aspect))
        for y in 0..<height {
            for x in 12..<(width - 12) { pixels[(y * width + x) * 4] = 180 }
        }
        XCTAssertTrue(CastMovieProbe.hasBars(pixels, aspect: aspect))
        XCTAssertFalse(CastMovieProbe.hasBars(pixels, aspect: 16.0 / 9.0))
        pixels[5 * 4] = 255
        pixels[(width + 5) * 4] = 255
        XCTAssertTrue(CastMovieProbe.hasBars(pixels, aspect: aspect), "Ignore a small system indicator.")
        pixels[(2 * width + 5) * 4] = 255
        XCTAssertFalse(CastMovieProbe.hasBars(pixels, aspect: aspect))
        XCTAssertFalse(CastMovieProbe.hasBars([], aspect: aspect))
    }

    func testCaptureProbeUsesBothAxesAndIgnoresSingleTransitions() {
        let context = CIContext(options: [.cacheIntermediates: false])
        let canvas = CGRect(x: 0, y: 0, width: 180, height: 390)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: canvas)
        let plain = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: canvas)
        let movie = plain.cropped(to: canvas.insetBy(dx: 0, dy: 35)).composited(over: black)
        var probe = ScreenCastMovieProbe()
        XCTAssertFalse(probe.detect(in: movie, context: context, now: 0))
        XCTAssertFalse(probe.detect(in: movie, context: context, now: 0.01))
        XCTAssertTrue(probe.detect(in: movie, context: context, now: 0.5))
        XCTAssertTrue(probe.detect(in: plain, context: context, now: 1))
        XCTAssertFalse(probe.detect(in: plain, context: context, now: 1.5))
        let landscape = movie.oriented(.left)
        XCTAssertFalse(probe.detect(in: landscape, context: context, now: 2))
        XCTAssertTrue(probe.detect(in: landscape, context: context, now: 2.5))
        XCTAssertFalse(probe.detect(in: plain, context: context, now: 2.51))
    }

    func testLandscapeMoviesFillTheDisplayAndRetainTheOriginalAspectOption() {
        var display = CastPresentation()
        let screen = CGSize(width: 776, height: 480)
        display.receive(width: 180, height: 390)
        XCTAssertFalse(display.isLandscape)
        XCTAssertFalse(display.stretch)
        display.receive(width: 180, height: 390, hasMovieBars: true)
        XCTAssertEqual(display.leftTurns, 1)
        XCTAssertTrue(display.stretch)
        let bounds = display.imageBounds(in: screen)
        XCTAssertEqual(bounds.width, screen.height)
        XCTAssertEqual(bounds.height * 320 / 390, screen.width, accuracy: 0.01)
        display.toggleSizing()
        XCTAssertFalse(display.stretch)
        XCTAssertEqual(display.imageBounds(in: screen), CGSize(width: 480, height: 776))
        display.receive(width: 390, height: 180, hasMovieBars: true)
        XCTAssertEqual(display.leftTurns, 0)
        XCTAssertTrue(display.isLandscape)
        XCTAssertFalse(display.stretch)
        display.updateCameraSide(.right)
        display.receive(width: 180, height: 390, hasMovieBars: true)
        XCTAssertEqual(display.leftTurns, 3)
        display.receive(width: 180, height: 390, hasMovieBars: true)
        XCTAssertEqual(display.leftTurns, 3, "A tilt must not flip the same video.")
    }

    @MainActor
    func testManualRotationWorksOnAStaticFrameAndResetRestoresPortrait() throws {
        let controller = ScreenCastViewController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 776, height: 480)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 195)).image { renderer in
            UIColor.orange.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 90, height: 195))
        }
        let frame = ScreenCastFrame(image: image, hasMovieBars: false)
        var state: [Bool] = []
        controller.onFullscreenChange = { state.append($0) }
        controller.display(frame)
        controller.view.layoutIfNeeded()
        let surface = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIImageView }
            .first { $0.accessibilityIdentifier == "cast.car.screen" })
        let keys = controller.view.subviews.compactMap { $0 as? UIStackView }
            .flatMap { $0.arrangedSubviews }.compactMap { $0 as? UIButton }
        let rotate = try XCTUnwrap(keys.first { $0.accessibilityIdentifier == "cast.car.rotate" })
        let reset = try XCTUnwrap(keys.first { $0.accessibilityIdentifier == "cast.car.automatic" })
        XCTAssertTrue(reset.isHidden)
        XCTAssertEqual(surface.contentMode, .scaleAspectFit)
        rotate.sendActions(for: .touchUpInside)
        XCTAssertFalse(reset.isHidden)
        XCTAssertEqual(surface.frame.width, 776, accuracy: 0.01)
        XCTAssertEqual(surface.frame.height, 480, accuracy: 0.01)
        XCTAssertEqual(surface.contentMode, .scaleToFill)
        controller.display(frame)
        XCTAssertEqual(surface.transform.b, -1, accuracy: 0.01)
        reset.sendActions(for: .touchUpInside)
        XCTAssertTrue(surface.transform.isIdentity)
        XCTAssertEqual(surface.contentMode, .scaleAspectFit)
        controller.display(nil)
        XCTAssertTrue(rotate.isHidden)
        XCTAssertEqual(state.first, true)
        XCTAssertEqual(state.last, false)
    }

    @MainActor
    func testLateCameraSideChangesOnlyAConfirmedSidewaysMovie() {
        XCTAssertEqual(CastCameraSide(.landscapeLeft), .left)
        XCTAssertEqual(CastCameraSide(.landscapeRight), .right)
        var display = CastPresentation()
        display.receive(width: 180, height: 390, hasMovieBars: true)
        let screen = CGSize(width: 776, height: 480)
        let originalBounds = display.imageBounds(in: screen)
        XCTAssertEqual(display.leftTurns, 1)
        display.updateCameraSide(CastCameraSide(.landscapeRight))
        XCTAssertEqual(display.leftTurns, 3)
        XCTAssertEqual(display.imageBounds(in: screen), originalBounds)
        for orientation in [UIDeviceOrientation.unknown, .faceUp, .faceDown, .portrait, .portraitUpsideDown] {
            display.updateCameraSide(CastCameraSide(orientation))
            XCTAssertEqual(display.leftTurns, 3)
        }
        display.updateCameraSide(CastCameraSide(.landscapeLeft))
        XCTAssertEqual(display.leftTurns, 1)
        display.receive(width: 390, height: 180, hasMovieBars: true)
        display.updateCameraSide(.right)
        XCTAssertEqual(display.leftTurns, 0)
        display.receive(width: 180, height: 390)
        XCTAssertEqual(display.leftTurns, 0)
    }

    func testHalfTurnLocksBothLandscapeLayoutsWithoutChangingFill() {
        for landscape in [false, true] {
            var display = CastPresentation()
            let screen = CGSize(width: 776, height: 480)
            let width: CGFloat = landscape ? 390 : 180
            let height: CGFloat = landscape ? 180 : 390
            display.receive(width: width, height: height, hasMovieBars: true)
            let bounds = display.imageBounds(in: screen)
            let angle = display.leftTurns
            display.rotateHalfTurn()
            let corrected = (angle + 2) % 4
            XCTAssertEqual(display.leftTurns, corrected)
            XCTAssertTrue(display.isManual && display.stretch)
            XCTAssertEqual(display.imageBounds(in: screen), bounds)
            for side in [CastCameraSide.right, .left, .right] {
                display.updateCameraSide(side)
                display.receive(width: width, height: height, hasMovieBars: true)
                XCTAssertEqual(display.leftTurns, corrected)
                XCTAssertTrue(display.stretch)
            }
            display.receive(width: height, height: width)
            XCTAssertEqual(display.leftTurns, 0)
            display.receive(width: width, height: height, hasMovieBars: true)
            XCTAssertEqual(display.leftTurns, corrected)
            display.toggleSizing()
            display.rotateHalfTurn()
            XCTAssertEqual(display.leftTurns, angle)
            XCTAssertFalse(display.stretch)
            display.resetOrientation()
            XCTAssertFalse(display.isManual)
            XCTAssertEqual(display.leftTurns, landscape ? 0 : 3)
        }
    }

    @MainActor
    func testOneTapHalfTurnCorrectsAnAlreadyHorizontalFrame() throws {
        let controller = ScreenCastViewController()
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 776, height: 480)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 195, height: 90)).image { renderer in
            UIColor.orange.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 195, height: 90))
        }
        let frame = ScreenCastFrame(image: image, hasMovieBars: true)
        controller.display(frame)
        controller.view.layoutIfNeeded()
        let surface = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIImageView }
            .first { $0.accessibilityIdentifier == "cast.car.screen" })
        let buttons = controller.view.subviews.compactMap { $0 as? UIStackView }
            .flatMap { $0.arrangedSubviews }.compactMap { $0 as? UIButton }
        let flip = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "cast.car.halfTurn" })
        let automatic = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier == "cast.car.automatic" })
        XCTAssertFalse(flip.isHidden)
        XCTAssertEqual(flip.configuration?.title, "180°")
        XCTAssertEqual(flip.accessibilityLabel, String(localized: "Görüntüyü 180° döndür"))
        let original = surface.bounds
        XCTAssertTrue(surface.transform.isIdentity)
        flip.sendActions(for: .touchUpInside)
        controller.updateOrientation(.landscapeRight)
        controller.display(frame)
        XCTAssertEqual(surface.transform.a, -1, accuracy: 0.0001)
        XCTAssertEqual(surface.transform.d, -1, accuracy: 0.0001)
        XCTAssertEqual(surface.bounds, original)
        XCTAssertEqual(surface.contentMode, .scaleToFill)
        XCTAssertFalse(automatic.isHidden)
        automatic.sendActions(for: .touchUpInside)
        XCTAssertTrue(surface.transform.isIdentity)
        controller.display(nil)
        XCTAssertTrue(flip.isHidden)
        controller.display(frame)
        XCTAssertTrue(surface.transform.isIdentity)
    }

    func testStoppedOrReplacedCaptureCannotDeliverOldFrames() {
        var state = CastSessionState()
        let first = state.begin()
        XCTAssertTrue(state.update(.sharing, for: first))
        state.stop()
        XCTAssertFalse(state.accepts(first))
        XCTAssertFalse(state.update(.sharing, for: first))
        XCTAssertEqual(state.phase, .ready)
        let second = state.begin()
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(state.update(.failed("old error"), for: first))
        XCTAssertTrue(state.update(.starting, for: second))
        XCTAssertTrue(state.phase.isRunning)
    }

    func testLatestFrameMailboxCoalescesAndClearsWithoutAccumulation() {
        let mailbox = CastLatestValue<Int>()
        for frame in 0..<10_000 { mailbox.replace(with: frame) }
        XCTAssertEqual(mailbox.take(), 9_999)
        XCTAssertNil(mailbox.take())
        mailbox.replace(with: 10_000)
        mailbox.clear()
        XCTAssertNil(mailbox.take())
    }

    func testMailboxCanPublishAndConsumeConcurrently() {
        let mailbox = CastLatestValue<Int>()
        DispatchQueue.concurrentPerform(iterations: 1_000) { index in
            mailbox.replace(with: index)
            _ = mailbox.take()
        }
        mailbox.replace(with: 1_001)
        XCTAssertEqual(mailbox.take(), 1_001)
    }

    func testTrailingFrameRendersWithoutAnotherSourceFrame() {
        var throttle = CastFrameThrottle<String>()
        throttle.replace(with: "first")
        XCTAssertEqual(throttle.takeIfDue(at: 10), "first")
        throttle.replace(with: "last character")
        XCTAssertGreaterThan(throttle.delay(at: 10.01) ?? 0, 0)
        XCTAssertNil(throttle.takeIfDue(at: 10.01))
        // No later offer: the deadline must still deliver this final frame.
        XCTAssertEqual(throttle.takeIfDue(at: 10.07), "last character")
        XCTAssertNil(throttle.delay(at: 10.08))
        XCTAssertNil(throttle.takeIfDue(at: 10.08))
    }

    func testPendingFramesCoalesceAndPauseReleasesSample() {
        final class Frame {}
        var throttle = CastFrameThrottle<Frame>()
        weak var replaced: Frame?
        weak var pending: Frame?
        do {
            let first = Frame()
            replaced = first
            throttle.replace(with: first)
        }
        XCTAssertNotNil(replaced)
        do {
            let second = Frame()
            pending = second
            throttle.replace(with: second)
        }
        XCTAssertNil(replaced)
        XCTAssertNotNil(pending)
        throttle.clear()
        XCTAssertNil(pending)
        XCTAssertNil(throttle.takeIfDue(at: 20))
    }
}
