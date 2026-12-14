import SwiftUI

private struct PhoneAdvancedTools: View {
    let allowsParkedBrowser: Bool
    let openParkedBrowser: () -> Void
    let openTrialURL: (URL) -> Void
    @State private var confirmsParked = false
    @State private var guide: DisplayGuide?

    var body: some View {
        List {
            #if DEBUG
            Section("Tanılama") {
                NavigationLink {
                    VehicleTrialPanel(openYouTube: openTrialURL)
                } label: {
                    Label("Araç testleri", systemImage: "checklist")
                }
                .accessibilityIdentifier("discover.vehicleTrials")
            }
            #endif
            Section {
                Button { confirmsParked = true } label: {
                    Label("Telefondan AirPlay videosu aç", systemImage: "airplayvideo")
                }
                .accessibilityIdentifier("discover.parkedBrowser")
                .disabled(!allowsParkedBrowser)
                Button { guide = .screen } label: {
                    Label("Ekran yansıtma yardımı", systemImage: "rectangle.on.rectangle")
                }
                Button { guide = .app } label: {
                    Label("Uygulamadan AirPlay yardımı", systemImage: "airplayvideo")
                }
            } header: {
                Text("Diğer ekranlar")
            } footer: {
                Text("Bu araçlar AirPlay uyumlu ekranlar içindir. CarPlay tarayıcısını araç ekranından açabilirsin.")
            }
        }
        .phoneListBackground()
        .navigationTitle("Gelişmiş araçlar")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Araç park halinde mi?", isPresented: $confirmsParked) {
            Button("Evet, park halindeyim", action: openParkedBrowser)
            Button("Vazgeç", role: .cancel) {}
        }
        .sheet(item: $guide) { guide in
            NavigationStack {
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: guide == .screen ? "rectangle.on.rectangle" : "airplayvideo")
                        .font(.largeTitle).foregroundStyle(CarPlayVideoTheme.accent)
                    Text(guide == .screen
                         ? "Denetim Merkezi’ni aç. Ekran Yansıtma’ya dokun ve uyumlu ekranını seç."
                         : "Videoyu açtığın uygulamada AirPlay düğmesine dokun ve uyumlu ekranını seç.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
                .navigationTitle(guide == .screen ? "Ekrana Yayınla" : "Bir uygulamadan yansıt")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Bitti") { self.guide = nil } }
            }
            .presentationDetents([.height(250), .medium])
            .presentationDragIndicator(.visible)
        }
    }

    private enum DisplayGuide: Int, Identifiable {
        case screen, app
        var id: Int { rawValue }
    }
}

struct PhoneSettingsView: View {
    var allowsParkedBrowser = false
    var openParkedBrowser: (() -> Void)? = nil
    var openTrialURL: ((URL) -> Void)? = nil
    @AppStorage(BrowserAdFilter.preferenceKey) private var filterAds = false
    @AppStorage(CarBrowserPreferences.autoVideoFocusKey) private var autoVideoFocus = true

    var body: some View {
        List {
            Section {
                Toggle("YouTube’da otomatik genişlet", isOn: $autoVideoFocus)
                    .accessibilityIdentifier("settings.autoVideoFocus")
            } header: {
                Text("CarPlay tarayıcısı")
            } footer: {
                Text("Dokunarak başlattığın videoları tam ekran açar. Bazı reklamlar da büyüyebilir.")
            }

            Section {
                Toggle("Üçüncü taraf reklamlarını filtrele", isOn: $filterAds)
                    .accessibilityIdentifier("settings.filterAds")
                    .onChange(of: filterAds) { _, enabled in BrowserAdFilter.shared.setEnabled(enabled) }
            } header: {
                Text("Telefon ve CarPlay tarayıcısı")
            } footer: {
                Text("Bilinen reklam ağlarından gelen bazı istekleri engeller. Video içi reklamlar devam edebilir. Site açılmazsa filtreyi kapatıp sayfayı yenile.")
            }

            Section("Kullanım") {
                Text("Araç park hâlindeyken CarPlay’den CarPlayVideo’yu aç. Park onayından sonra bir site seç veya adres yaz.")
                Text("Ana Sayfa’dan IPTV listelerine, yayın bağlantılarına ve kaydettiğin videolara ulaşabilirsin.")
                if let openParkedBrowser, let openTrialURL {
                    NavigationLink {
                        PhoneAdvancedTools(allowsParkedBrowser: allowsParkedBrowser,
                                           openParkedBrowser: openParkedBrowser, openTrialURL: openTrialURL)
                    } label: {
                        Label("Gelişmiş araçlar", systemImage: "wrench.and.screwdriver")
                    }
                    .accessibilityIdentifier("settings.advancedTools")
                }
            }
            Section("Destek") {
                NavigationLink {
                    PlaybackDiagnosticsView()
                } label: {
                    Label("Oynatma tanılama", systemImage: "waveform.path.ecg")
                }
            }
            Section {
                NavigationLink("Gizlilik") { PrivacyDetails() }
                    .accessibilityIdentifier("settings.privacy")
                NavigationLink {
                    LibraryCreditsView().navigationTitle("Açık kaynak lisansları")
                } label: {
                    Label("Açık kaynak lisansları", systemImage: "books.vertical")
                }
                .accessibilityIdentifier("settings.licenses")
            }
        }
        .phoneListBackground()
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PrivacyDetails: View {
    var body: some View {
        List {
            Section {
                Text("Kitaplığın, içe aktardığın dosyalar, IPTV listelerin ve favorilerin iPhone’unda tutulur. CarPlayVideo hesap, reklam veya kullanım izleme hizmeti kullanmaz.")
                    .accessibilityIdentifier("privacy.library")
                Text("Kaydedilenler’de bir kaydın menüsünden kaydı ve varsa yerel kopyasını silebilirsin. Bir siteyi Favoriler’den kaldırmak için sola kaydır. IPTV listelerini IPTV ekranından yönetebilirsin.")
            }
            Section {
                Text("Açtığın sayfa doğrudan ilgili siteye bağlanır. Siteler çerez kullanabilir. YouTube’da yaptığın aramalar ve açtığın videolar Google tarafından işlenir.")
                    .accessibilityIdentifier("privacy.web")
                Text("IPTV logoları, listenin belirttiği HTTPS sunucularından alınır. Son izlenenleri IPTV bölümünden temizleyebilirsin.")
            }
        }
        .phoneListBackground()
        .navigationTitle("Gizlilik")
        .navigationBarTitleDisplayMode(.inline)
    }
}
