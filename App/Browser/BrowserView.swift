import SwiftUI

@MainActor
struct BrowserView: View {
    @ObservedObject var session: BrowserSession
    @ObservedObject var favorites: BrowserFavorites
    let trial: VehicleTrialCase?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsTabs = false

    init(session: BrowserSession, favorites: BrowserFavorites, trial: VehicleTrialCase? = nil) {
        self.session = session
        self.favorites = favorites
        self.trial = trial
    }

    init(session: BrowserSession) {
        self.init(session: session, favorites: .shared)
    }

    var body: some View {
        BrowserScreen(
            tab: session.selectedTab, favorites: favorites,
            tabCount: session.tabs.count, fromTrial: trial != nil,
            showTabs: { showsTabs = true },
            newTab: { session.addTab() },
            close: { dismiss() }
        )
        .id(session.selectedTab.id)
        .task(id: session.selectedTab.id) {
            if let trial, session.selectedTab.isParkedCarTab {
                await VehicleTrialYouTube.observe(trial, tab: session.selectedTab)
            }
        }
        .sheet(isPresented: $showsTabs) {
            BrowserTabList(session: session)
        }
        .onAppear { session.setActive(scenePhase == .active) }
        .onDisappear { session.setActive(false) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.setActive(true) }
            if phase == .background { session.setActive(false) }
        }
    }
}

@MainActor
private struct BrowserScreen: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var favorites: BrowserFavorites
    let tabCount: Int
    let fromTrial: Bool
    let showTabs: () -> Void
    let newTab: () -> Void
    let close: () -> Void

    @State private var editingAddress = false
    @State private var address = ""
    @State private var showsAddressError = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(tab.title)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 62)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("browser.title")
                HStack {
                    Button {
                        finishEditing()
                        if fromTrial || tab.isHome { close() } else { tab.goHome() }
                    } label: {
                        if fromTrial {
                            Text("Bitti").padding(.horizontal, 8).frame(minHeight: 44)
                        } else {
                            Image(systemName: tab.isHome ? "xmark" : "house")
                                .font(.system(size: 17, weight: .semibold))
                                .modifier(BrowserCircle())
                        }
                    }
                    .accessibilityLabel(fromTrial ? NSLocalizedString("Test sonucuna dön", comment: "") : (tab.isHome ? NSLocalizedString("Tarayıcıyı kapat", comment: "") : NSLocalizedString("Tarayıcı başlangıç sayfası", comment: "")))
                    .accessibilityIdentifier("browser.close")
                    Spacer()
                    if tab.isParkedCarTab {
                        PlaybackRoutePicker(prioritizesVideo: true)
                            .frame(width: 44, height: 44)
                            .accessibilityIdentifier("browser.airplay")
                    }
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 54)

            ZStack(alignment: .top) {
                if tab.isHome {
                    BrowserStartPage(favorites: favorites, open: { url in
                        finishEditing()
                        tab.open(url)
                    })
                } else {
                    BrowserWebView(tab: tab)
                        .id(tab.id)
                        .accessibilityIdentifier("browser.page")
                }
                if !tab.isHome, tab.isLoading {
                    ProgressView(value: tab.progress)
                        .progressViewStyle(.linear)
                        .tint(CarPlayVideoTheme.accent)
                        .allowsHitTesting(false)
                }
                if let error = tab.errorMessage {
                    VStack(spacing: 12) {
                        Image(systemName: "globe")
                            .font(.title)
                            .foregroundStyle(.secondary)
                        Text(error)
                            .multilineTextAlignment(.center)
                        HStack {
                            Button("Başlangıca dön") { tab.goHome() }
                            if !tab.isHome {
                                Button("Yeniden dene") { tab.reload() }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CarPlayVideoTheme.background)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            browserBar
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .background(CarPlayVideoTheme.background.ignoresSafeArea())
        .alert("Bu adres açılamıyor", isPresented: $showsAddressError) {
            Button("Tamam") { addressFocused = true }
        } message: {
            Text("Bir web adresi veya arama sözcüğü gir.")
        }
    }

    private var browserBar: some View {
        HStack(spacing: 7) {
            Button {
                if editingAddress { finishEditing() } else { tab.goBack() }
            } label: {
                Image(systemName: editingAddress ? "xmark" : "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .modifier(BrowserCircle())
            }
            .disabled(!editingAddress && !tab.canGoBack)
            .opacity(!editingAddress && !tab.canGoBack ? 0.42 : 1)
            .accessibilityLabel(editingAddress ? NSLocalizedString("Adresi düzenlemekten vazgeç", comment: "") : NSLocalizedString("Geri", comment: ""))
            .accessibilityIdentifier("browser.back")

            HStack(spacing: 0) {
                if !editingAddress { siteMenu }
                if editingAddress {
                    TextField("Ara veya web sitesi gir", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.webSearch)
                        .submitLabel(.go)
                        .focused($addressFocused)
                        .padding(.leading, 12)
                        .onSubmit {
                            let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
                            if input.isEmpty || tab.submit(input) {
                                finishEditing()
                            } else {
                                showsAddressError = true
                            }
                        }
                        .onAppear { addressFocused = true }
                        .accessibilityIdentifier("browser.address.field")
                    if !address.isEmpty {
                        Button { address = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 40, height: 44)
                        }
                        .accessibilityLabel("Adresi temizle")
                    }
                } else {
                    Button {
                        address = tab.isHome ? "" : tab.url?.absoluteString ?? ""
                        editingAddress = true
                    } label: {
                        Text(tab.isHome ? NSLocalizedString("Ara veya web sitesi gir", comment: "") : tab.displayHost)
                            .font(.body)
                            .foregroundStyle(tab.isHome ? .secondary : .primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.76)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: tab.isHome ? .leading : .center)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(tab.isHome ? NSLocalizedString("Ara veya web sitesi gir", comment: "") : String(localized: "Adresi düzenle") + ", " + tab.displayHost)
                    .accessibilityIdentifier("browser.address")
                    if !tab.isHome {
                        Button {
                            if tab.isLoading { tab.stop() } else { tab.reload() }
                        } label: {
                            Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                                .font(.system(size: 18))
                                .frame(width: 40, height: 44)
                        }
                        .accessibilityLabel(tab.isLoading ? NSLocalizedString("Yüklemeyi durdur", comment: "") : NSLocalizedString("Sayfayı yenile", comment: ""))
                        .accessibilityIdentifier("browser.reload")
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(CarPlayVideoTheme.surface, in: Capsule())
            .overlay {
                Capsule().strokeBorder(editingAddress ? CarPlayVideoTheme.accent : CarPlayVideoTheme.edge, lineWidth: 1)
                    .allowsHitTesting(false)
            }

            Button {
                finishEditing()
                showTabs()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 2.5)
                        .stroke(lineWidth: 1.2)
                        .frame(width: 13, height: 12)
                        .offset(x: -2.5, y: -2.5)
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(CarPlayVideoTheme.surface)
                        .overlay { RoundedRectangle(cornerRadius: 2.5).stroke(lineWidth: 1.2) }
                        .overlay {
                            Text(String(tabCount))
                                .font(.system(size: 8, weight: .semibold))
                                .minimumScaleFactor(0.65)
                                .lineLimit(1)
                        }
                        .frame(width: 14, height: 13)
                        .offset(x: 2.5, y: 2.5)
                }
                .modifier(BrowserCircle())
            }
            .accessibilityLabel("Sekmeler, \(tabCount)")
            .accessibilityIdentifier("browser.tabs")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private var siteMenu: some View {
        Menu {
            Button("Yeni sekme", systemImage: "plus", action: newTab)
            Button("Başlangıç sayfası", systemImage: "house") { tab.goHome() }
                .disabled(tab.isHome)
            Button("İleri", systemImage: "chevron.forward") { tab.goForward() }
                .disabled(!tab.canGoForward)
            if !tab.isHome, let url = tab.url, BrowserAddress.isWebURL(url) {
                let saved = favorites.contains(url)
                Button(saved ? NSLocalizedString("Favorilerden çıkar", comment: "") : NSLocalizedString("Favorilere ekle", comment: ""),
                       systemImage: saved ? "star.slash" : "star") {
                    favorites.toggle(title: tab.title, url: url)
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 41, height: 44)
        }
        .accessibilityLabel("Tarayıcı menüsü")
        .accessibilityIdentifier("browser.menu")
    }

    private func finishEditing() {
        addressFocused = false
        editingAddress = false
    }
}

private struct BrowserCircle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(width: 44, height: 44)
            .background(CarPlayVideoTheme.surface, in: Circle())
            .overlay { Circle().strokeBorder(CarPlayVideoTheme.edge, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(Circle())
    }
}

@MainActor
private struct BrowserTabList: View {
    @ObservedObject var session: BrowserSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(session.tabs) { tab in
                    HStack {
                        Button {
                            session.select(tab)
                            dismiss()
                        } label: {
                            BrowserTabLabel(tab: tab, selected: session.selectedTab.id == tab.id)
                        }
                        .buttonStyle(.plain)
                        Button {
                            session.close(tab)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Sekmeyi kapat")
                    }
                }
            }
            .phoneListBackground()
            .navigationTitle("Sekmeler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Bitti") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        session.addTab()
                        dismiss()
                    } label: {
                        Label("Yeni sekme", systemImage: "plus")
                    }
                    .accessibilityIdentifier("browser.newTab")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

@MainActor
private struct BrowserTabLabel: View {
    @ObservedObject var tab: BrowserTab
    let selected: Bool

    var body: some View {
        HStack {
            Image(systemName: selected ? "checkmark.circle.fill" : "globe")
                .foregroundStyle(selected ? CarPlayVideoTheme.accent : CarPlayVideoTheme.secondary)
            VStack(alignment: .leading) {
                Text(tab.isHome ? NSLocalizedString("Tarayıcı", comment: "") : tab.title)
                    .lineLimit(1)
                if !tab.isHome {
                    Text(tab.displayHost)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
