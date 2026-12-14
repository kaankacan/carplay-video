import AVFAudio
import SwiftUI

struct PhoneTabs: View {
    private enum Tab: Hashable { case home, favorites, cast, browser }
    private enum Sheet: String, Identifiable {
        case library, settings
        var id: String { rawValue }
    }

    @ObservedObject var library: MediaLibrary
    @StateObject private var browser = BrowserSession()
    @ObservedObject private var favorites = BrowserFavorites.shared
    @ObservedObject private var handoff = ParkedBrowserHandoff.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected = Tab.home
    @State private var sheet: Sheet?
    @State private var showsBrowser = false
    @State private var opensLibraryAfterBrowser = false
    @State private var opensBrowserAfterSheet = false
    @State private var browserTrial: VehicleTrialCase?
    @State private var incomingURL: URL?

    var body: some View {
        TabView(selection: $selected) {
            NavigationStack {
                PhoneHomeView(openBrowser: openBrowser, openSite: openSite,
                              openLibrary: { sheet = .library }, openCast: { selected = .cast })
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { settingsButton } }
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(Tab.home)

            NavigationStack {
                PhoneFavoritesView(favorites: favorites, openSite: openSite)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { settingsButton } }
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(Tab.favorites)

            NavigationStack {
                ScreenCastPhoneView()
                    .navigationTitle("Yayınla")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { settingsButton } }
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(Tab.cast)

            NavigationStack {
                PhoneBrowserDirectory(favorites: favorites, openBrowser: openBrowser, openSite: openSite)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { settingsButton } }
            }
            .toolbar(.hidden, for: .tabBar)
            .tag(Tab.browser)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 2) {
                tabButton(.home, "Ana Sayfa", "house")
                tabButton(.favorites, "Favoriler", "star")
                tabButton(.cast, "Yayınla", "airplayvideo")
                tabButton(.browser, "Tarayıcı", "safari")
            }
            .padding(5)
            .phonePanel(radius: 28)
            .frame(maxWidth: 540)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(CarPlayVideoTheme.background)
        }
        .preferredColorScheme(.dark)
        .tint(CarPlayVideoTheme.accent)
        .task { library.drainInbox() }
        .onChange(of: handoff.pending, initial: true) { _, _ in presentPendingBrowser() }
        .onChange(of: handoff.carMode) { previous, current in
            if browserTrial != nil, !handoff.allowsPhoneStart || (previous == .parked && current == nil) {
                showsBrowser = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                library.drainInbox()
                presentPendingBrowser()
            }
        }
        .onOpenURL { url in
            selected = .home
            incomingURL = url
            opensBrowserAfterSheet = false
            if showsBrowser {
                opensLibraryAfterBrowser = true
                showsBrowser = false
            } else {
                sheet = .library
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: CarVideoPlayer.willTakePlayback)) { _ in
            if showsBrowser { browser.pauseAll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenCastSession.willStart)) { _ in
            browser.pauseAll()
        }
        .sheet(item: $sheet, onDismiss: {
            if opensBrowserAfterSheet {
                opensBrowserAfterSheet = false
                showsBrowser = true
            }
        }) { destination in
            switch destination {
            case .library:
                LibraryView(library: library, incomingURL: $incomingURL)
                    .environment(\.colorScheme, .dark)
                    .tint(CarPlayVideoTheme.accent)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        HStack {
                            Text("Kaydedilenler").font(.headline)
                            Spacer()
                            Button("Bitti") { sheet = nil }
                                .accessibilityIdentifier("phone.library.close")
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(CarPlayVideoTheme.background)
                        .foregroundStyle(CarPlayVideoTheme.foreground)
                    }
            case .settings:
                NavigationStack {
                    PhoneSettingsView(allowsParkedBrowser: handoff.allowsPhoneStart, openParkedBrowser: {
                        if handoff.openFromPhone(in: browser) { showParkedBrowser() }
                    }, openTrialURL: { url in
                        if handoff.openFromPhone(url, in: browser) {
                            browserTrial = url == VehicleTrialYouTube.embedURL ? .youTubeEmbed : .youTube
                            showParkedBrowser()
                        }
                    })
                    .navigationTitle("Ayarlar")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Bitti") { sheet = nil }
                                .accessibilityIdentifier("phone.settings.close")
                        }
                    }
                }
            }
        }
        .fullScreenCover(isPresented: $showsBrowser, onDismiss: {
            browserTrial = nil
            if opensLibraryAfterBrowser {
                opensLibraryAfterBrowser = false
                sheet = .library
            }
        }) {
            BrowserView(session: browser, favorites: favorites, trial: browserTrial)
        }
    }

    private func tabButton(_ tab: Tab, _ title: String, _ symbol: String) -> some View {
        let active = selected == tab
        return Button { selected = tab } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .symbolVariant(active && tab != .cast ? .fill : .none)
                    .font(.system(size: 19, weight: .semibold))
                    .frame(height: 23)
                if !typeSize.isAccessibilitySize {
                    Text(LocalizedStringKey(title))
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(active ? CarPlayVideoTheme.background : CarPlayVideoTheme.secondary)
            .background(active ? CarPlayVideoTheme.accent : Color.clear,
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePressStyle())
        .accessibilityLabel(Text(LocalizedStringKey(title)))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var settingsButton: some View {
        Button { sheet = .settings } label: {
            Image(systemName: "gearshape")
                .foregroundStyle(CarPlayVideoTheme.foreground)
        }
        .accessibilityLabel("Ayarlar")
        .accessibilityIdentifier("phone.settings")
    }

    private func openBrowser() {
        browser.selectOrdinaryTab()
        showsBrowser = true
    }

    private func openSite(_ url: URL) {
        browser.selectOrdinaryTab()
        browser.selectedTab.open(url)
        showsBrowser = true
    }

    private func presentPendingBrowser() {
        guard scenePhase == .active, handoff.presentPending(in: browser) else { return }
        showParkedBrowser()
    }

    private func showParkedBrowser() {
        NotificationCenter.default.post(name: CarVideoPlayer.phoneWillTakePlayback, object: nil)
        // An earlier audio-only selection may have changed the shared session to longFormAudio.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        selected = .browser
        if sheet != nil {
            opensBrowserAfterSheet = true
            sheet = nil
        } else {
            showsBrowser = true
        }
    }
}
