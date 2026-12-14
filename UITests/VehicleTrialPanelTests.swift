import XCTest

extension XCUIApplication {
    @MainActor
    func openAdvancedPhoneTools() {
        // Settings lives in the current phone screen's toolbar. Read the
        // labeled button instead of relying on SwiftUI's tab-bar hierarchy.
        let settings = buttons["Ayarlar"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 12), debugDescription)
        XCTAssertTrue(settings.isHittable, "The Settings control exists but is covered.\n\(debugDescription)")
        settings.tap()
        let preference = switches["settings.autoVideoFocus"].firstMatch
        XCTAssertTrue(preference.waitForExistence(timeout: 8), "The Settings sheet did not open.\n\(debugDescription)")
        let advanced = descendants(matching: .any)["settings.advancedTools"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 8), "The advanced-tools route is missing.\n\(debugDescription)")
        for _ in 0..<4 where !advanced.isHittable { swipeUp() }
        XCTAssertTrue(advanced.isHittable)
        advanced.tap()
    }
}

final class VehicleTrialPanelTests: XCTestCase {
    @MainActor
    func testOfflineWebTrialPlaysBundledClipAndShowsItsMeasurementOnReturn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["CARPLAYVIDEO_TRIAL_TEST_SUITE"] = UUID().uuidString
        app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        app.openAdvancedPhoneTools()
        let panel = app.descendants(matching: .any)["discover.vehicleTrials"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 12))
        panel.tap()
        let webTrial = app.descendants(matching: .any)["vehicleTrial.case.webLocal"].firstMatch
        XCTAssertFalse(webTrial.exists)
        let optional = app.descendants(matching: .any)["vehicleTrial.optional"].firstMatch
        for _ in 0..<5 where !optional.isHittable { app.swipeUp() }
        XCTAssertTrue(optional.isHittable)
        optional.tap()
        XCTAssertTrue(webTrial.waitForExistence(timeout: 6))
        webTrial.tap()
        app.buttons["vehicleTrial.start"].tap()
        app.alerts.buttons["Evet, park hâlinde"].tap()
        let status = app.staticTexts["trial.player.status"]
        let loaded = NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Sessiz klip", "Konum")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: loaded, object: status)], timeout: 30),
                       .completed, "The bundled web player's document did not load.")
        let play = app.buttons["Sessiz klibi oynat"].firstMatch
        if play.exists && play.isHittable {
            play.tap()
        } else {
            // The silent Play control occupies the left half of the first 48 CSS points.
            let web = app.webViews.firstMatch
            XCTAssertTrue(web.exists)
            web.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: web.frame.width * 0.25, dy: 24)).tap()
        }
        let advancing = NSPredicate(format: "label MATCHES %@",
            "Sessiz klip · .*Konum [1-9][0-9]*[.,][0-9] sn · ([3-9]|[1-9][0-9]+) kare.*")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: advancing, object: status)], timeout: 18),
                       .completed, "Expected advancing media time and presented frames; last status was \(status.label)")
        app.buttons["trial.player.close"].tap()
        let measurement = app.staticTexts.matching(advancing).firstMatch
        for _ in 0..<5 where !measurement.isHittable { app.swipeUp() }
        XCTAssertTrue(measurement.exists)
    }

    @MainActor
    func testManualVehicleObservationPersistsAcrossAppRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["CARPLAYVIDEO_TRIAL_TEST_SUITE"] = UUID().uuidString
        func reveal(_ element: XCUIElement) {
            for _ in 0..<6 where !element.isHittable { app.swipeUp() }
            XCTAssertTrue(element.isHittable)
        }
        func openLocalTrial() {
            app.launchArguments += ["-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
            app.launch()
            XCTAssertTrue(app.buttons["discover.browser"].waitForExistence(timeout: 10))
            app.openAdvancedPhoneTools()
            let entry = app.descendants(matching: .any)["discover.vehicleTrials"].firstMatch
            reveal(entry)
            entry.tap()
            XCTAssertTrue(app.buttons["vehicleTrial.copy"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.descendants(matching: .any)["vehicleTrial.case.nativeLocal"].firstMatch.exists)
            let trial = app.descendants(matching: .any)["vehicleTrial.case.carLocal"].firstMatch
            XCTAssertTrue(trial.waitForExistence(timeout: 5))
            reveal(trial)
            trial.tap()
            XCTAssertFalse(app.buttons["vehicleTrial.start"].exists)
        }

        openLocalTrial()
        let display = app.descendants(matching: .any)["vehicleTrial.display"].firstMatch
        reveal(display)
        display.tap()
        let car = app.buttons["Araç ekranı"].firstMatch
        XCTAssertTrue(car.waitForExistence(timeout: 4))
        car.tap()
        let note = app.descendants(matching: .any)["vehicleTrial.note"].firstMatch
        reveal(note)
        note.tap()
        note.typeText("Kablo ile denedim.")
        XCTAssertEqual(note.value as? String, "Kablo ile denedim.")
        app.terminate()

        openLocalTrial()
        reveal(display)
        let displayed = "\(display.label) \(display.value as? String ?? "")"
        XCTAssertTrue(displayed.contains("Araç ekranı"), displayed)
        reveal(note)
        XCTAssertEqual(note.value as? String, "Kablo ile denedim.")

    }
}
