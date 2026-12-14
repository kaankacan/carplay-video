import CarPlay
import XCTest
@testable import CarPlayVideo

final class VehicleTrialRouteTests: XCTestCase {
    @available(iOS 27.0, *)
    @MainActor
    func testCarTestsOfferThreeNativeVideoSourcesAndAnAudioOnlyControl() throws {
        let scene = CarVideoSceneDelegate()
        scene.beginSession(videoSupported: true)
        defer { scene.endSession() }
        func rows(_ template: CPListTemplate) -> [CPListItem] {
            template.sections.flatMap { $0.items.compactMap { $0 as? CPListItem } }
        }
        scene.selectMode(.parked)
        XCTAssertTrue(rows(scene.makeRootTemplate(videoSupported: true)).contains { $0.text == "Araçta video testleri" })
        let menu = scene.makeVehicleTests()
        let feedback = try XCTUnwrap(rows(menu).first { $0.text == "Sonucu kaydet" })
        XCTAssertFalse(feedback.isEnabled)
        let clips = try XCTUnwrap(menu.sections.first).items.compactMap { $0 as? CPListItem }
        XCTAssertEqual(clips.compactMap(\.text), ["Yerel klip", "İnternetten MP4", "HLS yayını"])
        XCTAssertTrue(clips.allSatisfy { $0.handler != nil && $0.playbackConfiguration?.preferredPresentation == .video })
        scene.selectMode(.audioOnly)
        XCTAssertTrue(rows(scene.makeVehicleTests()).isEmpty)
        let audioRows = rows(scene.makeRootTemplate(videoSupported: true))
        XCTAssertFalse(audioRows.contains { $0.text == "Araçta video testleri" })
        let audio = try XCTUnwrap(audioRows.first { $0.text == "Araçta ses testi" })
        XCTAssertEqual(audio.playbackConfiguration?.preferredPresentation, .audio)
    }

    @available(iOS 27.0, *)
    @MainActor
    func testParkedConsentDoesNotUnlockNativeVideoTrialsOnUnsupportedConnection() {
        let scene = CarVideoSceneDelegate()
        scene.beginSession(videoSupported: false)
        defer { scene.endSession() }
        scene.selectMode(.parked)
        XCTAssertEqual(scene.mode, .parked)
        let home = scene.makeRootTemplate(videoSupported: false).sections.flatMap {
            $0.items.compactMap { $0 as? CPListItem }
        }
        XCTAssertTrue(home.contains { $0.text == "Tarayıcı" && $0.isEnabled })
        XCTAssertFalse(home.contains { $0.text == "Araçta video testleri" && $0.isEnabled })
        XCTAssertFalse(home.contains { $0.playbackConfiguration?.preferredPresentation == .video })
        XCTAssertTrue(scene.makeVehicleTests().sections.flatMap(\.items).isEmpty)
    }

    @available(iOS 27.0, *)
    @MainActor
    func testCarFeedbackWritesOnlyWhileParkedAndPreservesExistingNote() throws {
        let name = "CarPlayVideo.vehicleFeedback." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = VehicleTrialStore(defaults: defaults)
        store.update(.carLocal) {
            $0.note = "Kablolu"
            $0.measurement = "6 sn"
        }
        let scene = CarVideoSceneDelegate()
        scene.beginSession(videoSupported: true)
        defer { scene.endSession() }
        scene.selectMode(.parked)
        let menu = scene.makeFeedbackTemplate(for: .carLocal, store: store)
        let rows = menu.sections.flatMap { $0.items.compactMap { $0 as? CPListItem } }
        let success = try XCTUnwrap(rows.first { $0.text == "Araçta görüntü ve ses var" })
        let stalled = try XCTUnwrap(rows.first { $0.text == "Oynatma ilerlemedi" })
        try XCTUnwrap(success.handler)(success) {}
        scene.selectMode(.audioOnly)
        try XCTUnwrap(stalled.handler)(stalled) {}
        let saved = VehicleTrialStore(defaults: defaults).record(for: .carLocal)
        XCTAssertEqual(saved.display, .car)
        XCTAssertEqual(saved.sound, .car)
        XCTAssertEqual(saved.problem, .none)
        XCTAssertEqual(saved.note, "Kablolu")
        XCTAssertEqual(saved.measurement, "6 sn")
    }

    @MainActor
    func testSamePublicClipOpensInParkedBrowserByTwoRoutes() {
        let bridge = ParkedBrowserHandoff()
        let session = BrowserSession()
        let watch = VehicleTrialYouTube.watchURL
        let embed = VehicleTrialYouTube.embedURL
        XCTAssertEqual(try? MediaInput.parse(watch.absoluteString), try? MediaInput.parse(embed.absoluteString))
        XCTAssertTrue(bridge.openFromPhone(watch, in: session))
        XCTAssertTrue(session.selectedTab.isParkedCarTab)
        XCTAssertTrue(bridge.openFromPhone(embed, in: session))
        XCTAssertEqual(session.tabs.count, 2)
        XCTAssertNil(VehicleTrialYouTube.request(for: watch).value(forHTTPHeaderField: "Referer"))
        XCTAssertEqual(VehicleTrialYouTube.request(for: embed, bundleID: "org.carplayvideo.demo")
            .value(forHTTPHeaderField: "Referer"), "https://org.carplayvideo.demo/")
        bridge.updateCar(UUID(), mode: .audioOnly)
        XCTAssertFalse(bridge.openFromPhone(embed, in: session))
    }
}
