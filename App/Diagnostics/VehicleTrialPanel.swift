import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct VehicleTrialPanel: View {
    @StateObject private var store: VehicleTrialStore
    @State private var copied = false
    let openYouTube: (URL) -> Void

    init(openYouTube: @escaping (URL) -> Void) {
        self.openYouTube = openYouTube
#if DEBUG
        if let identifier = ProcessInfo.processInfo.environment["CARPLAYVIDEO_TRIAL_TEST_SUITE"],
           UUID(uuidString: identifier) != nil,
           let suite = UserDefaults(suiteName: "carplayvideo.ui-tests." + identifier) {
            _store = StateObject(wrappedValue: VehicleTrialStore(defaults: suite))
            return
        }
#endif
        _store = StateObject(wrappedValue: VehicleTrialStore.shared)
    }

    var body: some View {
        List {
            Section {
                Text("Denemeyi araç ekranında başlat. Aracından kaydettiğin sonuçları burada görebilir, kendi gözlemini ekleyebilirsin.")
                Button {
                    let bundle = Bundle.main
                    let report = store.report(
                        version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
                        build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
                        iOS: UIDevice.current.systemVersion
                    )
                    UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: report]], options: [.localOnly: true])
                    copied = true
                } label: {
                    Label(copied ? "Rapor kopyalandı" : "Raporu kopyala", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityIdentifier("vehicleTrial.copy")
            }
            Section("CarPlay ekranından başlat") {
                rows(VehicleTrialCase.carTests)
            }
            Section {
                TextField("Örn. 2024 Corolla, kablosuz CarPlay", text: $store.vehicleNote, axis: .vertical)
                    .lineLimit(1...3)
            } header: { Text("Araç ve bağlantı (isteğe bağlı)") }
            Section {
                NavigationLink {
                    List { rows(VehicleTrialCase.phoneTests) }
                        .navigationTitle("İsteğe bağlı iPhone kontrolleri")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Text("İsteğe bağlı iPhone kontrolleri")
                }
                .accessibilityIdentifier("vehicleTrial.optional")
            }
        }
        .onAppear { copied = false }
        .navigationTitle("Araç denemeleri")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func rows(_ tests: [VehicleTrialCase]) -> some View {
        ForEach(tests) { test in
            NavigationLink {
                VehicleTrialDetail(test: test, store: store, openYouTube: openYouTube)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(test.title)
                    Text(store.record(for: test).summary(for: test))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("vehicleTrial.case." + test.rawValue)
        }
    }
}

@MainActor
private struct VehicleTrialDetail: View {
    let test: VehicleTrialCase
    @ObservedObject var store: VehicleTrialStore
    let openYouTube: (URL) -> Void
    @ObservedObject private var handoff = ParkedBrowserHandoff.shared
    @State private var confirmsParked = false
    @State private var showsPlayer = false
    @State private var confirmsReset = false
    @FocusState private var noteFocused: Bool

    var body: some View {
        Form {
            Section(test.startsOnCar ? "CarPlay ekranında" : "iPhone’da") {
                Text(test.instructions)
                if !test.startsOnCar {
                    Button {
                        noteFocused = false
                        guard handoff.allowsPhoneStart else { return }
                        if handoff.carMode == .parked { start() } else { confirmsParked = true }
                    } label: {
                        Label(test == .youTube || test == .youTubeEmbed ? "Tarayıcıda aç" : "Oynatıcıyı aç",
                              systemImage: "play.circle")
                    }
                    .disabled(!handoff.allowsPhoneStart)
                    .accessibilityIdentifier("vehicleTrial.start")
                    if !handoff.allowsPhoneStart {
                        Text("Video için araç ekranında park modunu seç.").font(.footnote)
                    }
                }
            }
            Section("Beklenen sonuç") { Text(test.expected) }
            Section("Gözlemin") {
                Picker(test == .carPlayAddress ? "Sayfa nerede açıldı?" : "Görüntü", selection: saved(\.display)) {
                    ForEach(VehicleTrialDisplay.allCases, id: \.self) { Text($0.label(for: test)).tag($0) }
                }
                .accessibilityIdentifier("vehicleTrial.display")
                if test != .carPlayAddress {
                    Picker("Ses", selection: saved(\.sound)) {
                        ForEach(VehicleTrialSound.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("vehicleTrial.sound")
                    Picker("Sorun", selection: saved(\.problem)) {
                        ForEach(VehicleTrialProblem.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .accessibilityIdentifier("vehicleTrial.problem")
                }
                TextField("Not veya hata mesajı", text: saved(\.note), axis: .vertical)
                    .lineLimit(1...5).focused($noteFocused)
                    .accessibilityIdentifier("vehicleTrial.note")
            }
            .pickerStyle(.menu)
            let record = store.record(for: test)
            if !record.measurement.isEmpty {
                Section("Son oynatıcı ölçümü") { Text(record.measurement).font(.callout) }
            }
            if record != VehicleTrialRecord() {
                Section {
                    Button("Bu denemenin kaydını sil", role: .destructive) { confirmsReset = true }
                }
            }
        }
        .navigationTitle(test.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Araç park hâlinde mi?", isPresented: $confirmsParked) {
            Button("Evet, park hâlinde") { start() }
            Button("Vazgeç", role: .cancel) {}
        }
        .confirmationDialog("Bu denemenin notu ve sonuçları silinsin mi?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Kaydı sil", role: .destructive) { store.reset(test) }
            Button("Vazgeç", role: .cancel) {}
        }
        .sheet(isPresented: $showsPlayer) {
            VehicleTrialPlayerView(test: test) { measurement in
                store.update(test) { $0.measurement = measurement }
            }
        }
        .onChange(of: handoff.carMode) { previous, current in
            if !handoff.allowsPhoneStart || (previous == .parked && current == nil) {
                confirmsParked = false
                showsPlayer = false
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Bitti") { noteFocused = false }
            }
        }
    }

    private func saved<Value>(_ key: WritableKeyPath<VehicleTrialRecord, Value>) -> Binding<Value> {
        Binding(get: { store.record(for: test)[keyPath: key] },
                set: { newValue in store.update(test) { $0[keyPath: key] = newValue } })
    }

    private func start() {
        guard !test.startsOnCar, handoff.allowsPhoneStart else { return }
        switch test {
        case .youTube: openYouTube(VehicleTrialYouTube.watchURL)
        case .youTubeEmbed: openYouTube(VehicleTrialYouTube.embedURL)
        default: showsPlayer = true
        }
    }
}
