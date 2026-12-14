import CarVideoCore
import Foundation
import XCTest

final class CastStateTests: XCTestCase {
    func testOldCaptureCannotAffectNewSession() {
        var session = CastSessionState()
        let first = session.begin()
        XCTAssertTrue(session.update(.sharing, for: first))
        XCTAssertTrue(session.phase.isRunning)
        session.stop()
        XCTAssertFalse(session.accepts(first))
        let next = session.begin()
        XCTAssertFalse(session.update(.failed("Late callback"), for: first))
        XCTAssertEqual(session.phase, .choosing)
        XCTAssertTrue(session.update(.paused, for: next))
        XCTAssertEqual(session.token, next)
    }

    func testManualRotationSurvivesLateOrientationHints() {
        var display = CastPresentation()
        display.receive(width: 0, height: 0)
        XCTAssertFalse(display.hasFrame)
        display.receive(width: 180, height: 390, hasMovieBars: true)
        XCTAssertTrue(display.stretch)
        XCTAssertEqual(display.leftTurns, 1)
        display.rotateHalfTurn()
        display.updateCameraSide(.left)
        XCTAssertEqual(display.leftTurns, 3)
        display.toggleSizing()
        XCTAssertEqual(display.imageBounds(in: CGSize(width: 800, height: 480)),
                       CGSize(width: 480, height: 800))
        display.resetOrientation()
        XCTAssertEqual(display.leftTurns, 1)
        XCTAssertFalse(display.isManual)
    }
}
