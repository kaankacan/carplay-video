import Combine
import Foundation

enum VehicleTrialDisplay: String, CaseIterable, Codable {
    case unrecorded, phone, car, both, none
    var label: String {
        switch self {
        case .unrecorded: return "Seçilmedi"
        case .phone: return "iPhone ekranı"
        case .car: return "Araç ekranı"
        case .both: return "İki ekran"
        case .none: return "Görüntü yok"
        }
    }

    func label(for test: VehicleTrialCase) -> String {
        if test == .carPlayAddress && self == .none { return "Sayfa açılmadı" }
        return label
    }
}

enum VehicleTrialSound: String, CaseIterable, Codable {
    case unrecorded, phone, car, both, none
    var label: String {
        switch self {
        case .unrecorded: return "Seçilmedi"
        case .phone: return "iPhone hoparlörü"
        case .car: return "Araç hoparlörleri"
        case .both: return "Her ikisi"
        case .none: return "Ses yok"
        }
    }
}

enum VehicleTrialProblem: String, CaseIterable, Codable {
    case unrecorded, none, vehicleNotListed, carAppMissing, stalled, error
    var label: String {
        switch self {
        case .unrecorded: return "Seçilmedi"
        case .none: return "Sorun görmedim"
        case .vehicleNotListed: return "Araç AirPlay listesinde yok"
        case .carAppMissing: return "CarPlay uygulaması veya menüsü yok"
        case .stalled: return "Oynatma ilerlemedi"
        case .error: return "Hata veya uyarı çıktı"
        }
    }
}

struct VehicleTrialRecord: Codable, Equatable {
    var display = VehicleTrialDisplay.unrecorded
    var sound = VehicleTrialSound.unrecorded
    var problem = VehicleTrialProblem.unrecorded
    var note = ""
    var measurement = ""

    func summary(for test: VehicleTrialCase) -> String {
        var parts = [String]()
        if display != .unrecorded { parts.append(display.label(for: test)) }
        if sound != .unrecorded { parts.append(sound.label) }
        if problem != .unrecorded { parts.append(problem.label) }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        if !measurement.isEmpty { return "Oynatıcı ölçümü var" }
        return note.isEmpty ? "Denenmedi" : "Not kaydedildi"
    }
}

@MainActor
final class VehicleTrialStore: ObservableObject {
    static let shared = VehicleTrialStore()
    private let defaults: UserDefaults
    private static let prefix = "carplayvideo.vehicleTrial.v1."
    @Published private var records = [VehicleTrialCase: VehicleTrialRecord]()
    @Published var vehicleNote: String {
        didSet { defaults.set(vehicleNote, forKey: Self.prefix + "vehicleNote") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        vehicleNote = defaults.string(forKey: Self.prefix + "vehicleNote") ?? ""
        for test in VehicleTrialCase.allCases {
            guard let data = defaults.data(forKey: Self.prefix + test.rawValue),
                  let record = try? JSONDecoder().decode(VehicleTrialRecord.self, from: data) else { continue }
            records[test] = record
        }
    }

    func record(for test: VehicleTrialCase) -> VehicleTrialRecord { records[test] ?? VehicleTrialRecord() }

    func update(_ test: VehicleTrialCase, _ edit: (inout VehicleTrialRecord) -> Void) {
        var record = self.record(for: test)
        edit(&record)
        guard record != self.record(for: test), let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: Self.prefix + test.rawValue)
        records[test] = record
    }

    func reset(_ test: VehicleTrialCase) {
        defaults.removeObject(forKey: Self.prefix + test.rawValue)
        records[test] = nil
    }

    func report(version: String, build: String, iOS: String) -> String {
        var lines = ["CarPlayVideo araç denemesi", "Sürüm \(version) (\(build)) · iOS \(iOS)"]
        if !vehicleNote.isEmpty { lines.append("Araç ve bağlantı — " + vehicleNote) }
        let triedOnPhone = VehicleTrialCase.phoneTests.filter { record(for: $0) != VehicleTrialRecord() }
        for (heading, tests) in [("CarPlay ekranından başlatılanlar", VehicleTrialCase.carTests),
                                 ("İsteğe bağlı iPhone kontrolleri", triedOnPhone)] where !tests.isEmpty {
            lines += ["", heading]
            for test in tests {
                let item = record(for: test)
                lines.append("\(test.title) — \(item.summary(for: test))")
                if !item.measurement.isEmpty { lines.append("  Oynatıcı ölçümü — " + item.measurement) }
                if !item.note.isEmpty { lines.append("  Not — " + item.note) }
            }
        }
        return lines.joined(separator: "\n")
    }
}
