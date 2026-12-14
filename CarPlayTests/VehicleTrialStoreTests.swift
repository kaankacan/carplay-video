import XCTest
@testable import CarPlayVideo

final class VehicleTrialStoreTests: XCTestCase {
    @MainActor
    func testIndependentSourcesAndManualResultsSurviveReopeningTheStore() throws {
        let name = "vehicle-trial-unit-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = VehicleTrialStore(defaults: defaults)
        store.vehicleNote = "2022 model, kablosuz"
        let optionalHeader = "İsteğe bağlı iPhone kontrolleri"
        let emptyReport = store.report(version: "2.0", build: "91", iOS: "27.2")
        XCTAssertFalse(emptyReport.contains(optionalHeader))
        XCTAssertFalse(emptyReport.contains(VehicleTrialCase.nativeLocal.title))
        for test in VehicleTrialCase.carTests {
            XCTAssertTrue(emptyReport.contains("\(test.title) — Denenmedi"))
        }
        store.update(.remoteMP4) {
            $0.display = .phone
            $0.problem = .vehicleNotListed
            $0.note = "Araç listede görünmedi."
        }
        store.update(.carMP4) { $0.measurement = "Oynatma 2,3 sn ilerledi." }
        store.update(.carMP4) {
            $0.display = .car
            $0.sound = .car
        }
        store.update(.audioOnly) {
            $0.display = .none
            $0.sound = .car
            $0.problem = .none
        }
        let reopened = VehicleTrialStore(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        XCTAssertEqual(reopened.vehicleNote, store.vehicleNote)
        XCTAssertEqual(reopened.record(for: .remoteMP4), store.record(for: .remoteMP4))
        XCTAssertEqual(reopened.record(for: .carMP4).measurement, "Oynatma 2,3 sn ilerledi.")
        XCTAssertEqual(reopened.record(for: .carMP4).display, .car)
        XCTAssertEqual(reopened.record(for: .audioOnly).sound, .car)
        XCTAssertEqual(reopened.record(for: .youTubeEmbed).summary(for: .youTubeEmbed), "Denenmedi")
        let report = reopened.report(version: "2.0", build: "91", iOS: "27.2")
        for detail in [store.vehicleNote, "2.0 (91)", "iOS 27.2", optionalHeader,
                       "CarPlay ekranından başlatılanlar", "Araç listede görünmedi.",
                       "Oynatıcı ölçümü — Oynatma 2,3 sn ilerledi.", "Görüntü yok · Araç hoparlörleri"] {
            XCTAssertTrue(report.contains(detail), detail)
        }
        let sections = report.components(separatedBy: optionalHeader)
        XCTAssertTrue(sections[0].contains("CarPlay ekranından başlatılanlar"))
        let phoneSection = try XCTUnwrap(sections.dropFirst().first)
        XCTAssertTrue(phoneSection.contains(VehicleTrialCase.remoteMP4.title))
        XCTAssertFalse(phoneSection.contains("Denenmedi"))
        XCTAssertFalse(phoneSection.contains(VehicleTrialCase.youTubeEmbed.title))
        reopened.reset(.remoteMP4)
        let clearedStore = VehicleTrialStore(defaults: defaults)
        XCTAssertEqual(clearedStore.record(for: .remoteMP4), VehicleTrialRecord())
        XCTAssertEqual(clearedStore.record(for: .carMP4), reopened.record(for: .carMP4))
        XCTAssertFalse(clearedStore.report(version: "2.0", build: "91", iOS: "27.2").contains(optionalHeader))
        clearedStore.update(.carPlayAddress) { $0.display = .none }
        XCTAssertTrue(clearedStore.report(version: "2.0", build: "91", iOS: "27.2").contains("Tarayıcıdan adres girişi — Sayfa açılmadı"))
    }
}
