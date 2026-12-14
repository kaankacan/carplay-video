import Foundation

// Runs without an iOS simulator or recording permission.
@main
struct ScreenCastStateChecks {
    static func main() {
        var display = CastPresentation()
        display.receive(width: 0, height: 0)
        precondition(!display.fullscreen)
        display.receive(width: 720, height: 1280)
        precondition(display.fullscreen && !display.stretch)
        display.receive(width: 1280, height: 720)
        precondition(display.fullscreen && display.stretch)
        display.toggleSizing()
        precondition(!display.stretch)
        display.toggleFullscreen()
        display.receive(width: 720, height: 1280)
        display.receive(width: 1280, height: 720)
        precondition(!display.fullscreen && !display.stretch)
        display.toggleFullscreen()
        precondition(display.fullscreen && !display.stretch)
        display.toggleSizing()
        precondition(display.stretch)
        let screen = CGSize(width: 776, height: 480)
        var movie = CastPresentation()
        movie.receive(width: 180, height: 390)
        precondition(movie.leftTurns == 0 && !movie.stretch)
        movie.receive(width: 180, height: 390, hasMovieBars: true)
        precondition(movie.leftTurns == 1 && movie.stretch)
        let fill = movie.imageBounds(in: screen)
        precondition(fill.width == screen.height)
        precondition(abs(fill.height * 320 / 390 - screen.width) < 0.01)
        movie.toggleSizing()
        let fitted = movie.imageBounds(in: screen)
        precondition(fitted.width == 480 && fitted.height == 776)
        movie.rotateLeft()
        movie.receive(width: 180, height: 390, hasMovieBars: true)
        precondition(movie.leftTurns == 2 && movie.isManual)
        movie.resetOrientation()
        precondition(movie.leftTurns == 1 && !movie.isManual)
        movie.receive(width: 390, height: 180, hasMovieBars: true)
        precondition(movie.leftTurns == 0 && movie.isLandscape)
        movie.receive(width: 180, height: 390, hasMovieBars: true)
        precondition(movie.leftTurns == 1)
        movie.updateCameraSide(.right) // orientation delivered after the frame
        precondition(movie.leftTurns == 3)
        movie.updateCameraSide(nil)
        movie.receive(width: 180, height: 390, hasMovieBars: true)
        precondition(movie.leftTurns == 3)
        movie.receive(width: 180, height: 390)
        precondition(movie.leftTurns == 0 && !movie.isLandscape)

        for landscape in [false, true] {
            var cast = CastPresentation()
            let width: CGFloat = landscape ? 390 : 180
            let height: CGFloat = landscape ? 180 : 390
            cast.receive(width: width, height: height, hasMovieBars: true)
            let initial = cast.leftTurns
            let bounds = cast.imageBounds(in: screen)
            cast.rotateHalfTurn()
            cast.updateCameraSide(.right)
            cast.receive(width: width, height: height, hasMovieBars: true)
            precondition(cast.isManual && cast.leftTurns == (initial + 2) % 4)
            let updated = cast.imageBounds(in: screen)
            precondition(cast.stretch && updated.width == bounds.width && updated.height == bounds.height)
            cast.resetOrientation()
            precondition(!cast.isManual && cast.leftTurns == (landscape ? 0 : 3))
        }

        var state = CastSessionState()
        let old = state.begin()
        precondition(state.phase == .choosing)
        precondition(state.update(.sharing, for: old))
        state.stop()
        precondition(!state.accepts(old))
        precondition(!state.update(.sharing, for: old))
        precondition(state.phase == .ready)
        let current = state.begin()
        precondition(current != old)
        precondition(!state.update(.failed("stale failure"), for: old))
        precondition(state.update(.paused, for: current))
        precondition(state.phase.isRunning)

        let mailbox = CastLatestValue<Int>()
        for frame in 0..<10_000 { mailbox.replace(with: frame) }
        precondition(mailbox.take() == 9_999)
        precondition(mailbox.take() == nil)
        mailbox.replace(with: 10_000)
        mailbox.clear()
        precondition(mailbox.take() == nil)
        DispatchQueue.concurrentPerform(iterations: 1_000) { frame in
            mailbox.replace(with: frame)
            _ = mailbox.take()
        }
        mailbox.replace(with: 10_001)
        precondition(mailbox.take() == 10_001)

        var throttle = CastFrameThrottle<String>()
        throttle.replace(with: "first")
        precondition(throttle.takeIfDue(at: 10) == "first")
        throttle.replace(with: "intermediate")
        throttle.replace(with: "final static frame")
        precondition((throttle.delay(at: 10.01) ?? 0) > 0)
        precondition(throttle.takeIfDue(at: 10.01) == nil)
        // No additional source frame is needed after the screen becomes idle.
        precondition(throttle.takeIfDue(at: 10.07) == "final static frame")
        precondition(throttle.delay(at: 10.08) == nil)
        throttle.replace(with: "discard on pause")
        throttle.clear()
        precondition(throttle.takeIfDue(at: 10.14) == nil)

        final class Frame {}
        var retained = CastFrameThrottle<Frame>()
        weak var oldFrame: Frame?
        weak var latestFrame: Frame?
        do { let frame = Frame(); oldFrame = frame; retained.replace(with: frame) }
        precondition(oldFrame != nil)
        do { let frame = Frame(); latestFrame = frame; retained.replace(with: frame) }
        precondition(oldFrame == nil && latestFrame != nil)
        retained.clear()
        precondition(latestFrame == nil)
        print("Screen capture lifecycle and bounded mailbox checks passed. No screen capture was started.")
    }
}
