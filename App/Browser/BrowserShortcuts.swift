import SwiftUI

struct BrowserShortcut: Identifiable {
    let id: String
    let name: String
    let url: URL

    init(_ id: String, _ name: String, _ address: String) {
        self.id = id
        self.name = name
        // Bundled destinations; named searches are explicit when a stable site is unknown.
        url = URL(string: address)!
    }

    var symbol: String {
        switch id {
        case "youtube", "vimeo", "dailymotion": return "play.rectangle"
        case "tv8", "nowtv", "tvplus", "trtizle", "pluto": return "play.tv"
        case "twitch": return "bubble.left.and.bubble.right"
        case "trthaber": return "newspaper"
        case "bein", "uefa", "trtspor", "ssport", "ntvspor", "nba", "f1", "tod": return "sportscourt"
        case "google": return "magnifyingglass"
        case "instagram": return "camera"
        case "tiktok": return "music.note"
        case "spotify": return "headphones"
        default: return "globe"
        }
    }
}

struct ShortcutSection: Identifiable {
    let title: String
    let sites: [BrowserShortcut]
    var id: String { title }

    static let google = BrowserShortcut("google", "Google", "https://www.google.com/")

    private static let allSites = [google] + directory.flatMap(\.sites)

    static func site(for url: URL) -> BrowserShortcut? {
        allSites.first { $0.url.host == url.host }
    }

    static let directory: [ShortcutSection] = [
        ShortcutSection(title: "Video ve Müzik", sites: [
            BrowserShortcut("youtube", "YouTube", "https://www.youtube.com/"),
            BrowserShortcut("vimeo", "Vimeo", "https://vimeo.com/"),
            BrowserShortcut("dailymotion", "Dailymotion", "https://www.dailymotion.com/")
        ]),
        ShortcutSection(title: "Canlı Yayın ve Spor", sites: [
            BrowserShortcut("nowtv", "NOW TV", "https://www.nowtv.com.tr/canli-yayin"),
            BrowserShortcut("tvplus", "TV+", "https://tvplus.com.tr/canli-tv"),
            BrowserShortcut("trtizle", "TRT İzle", "https://www.trtizle.com/"),
            BrowserShortcut("tv8", "TV8", "https://www.tv8.com.tr/canli-yayin"),
            BrowserShortcut("bein", "beIN SPORTS", "https://beinsports.com.tr/"),
            BrowserShortcut("uefa", "UEFA.tv", "https://www.uefa.tv/"),
            BrowserShortcut("trtspor", "TRT Spor", "https://www.trtspor.com.tr/"),
            BrowserShortcut("ssport", "S Sport Plus", "https://www.ssportplus.com/"),
            BrowserShortcut("ntvspor", "NTV Spor", "https://www.ntvspor.net/"),
            BrowserShortcut("trthaber", "TRT Haber", "https://www.trthaber.com/"),
            BrowserShortcut("nba", "NBA", "https://www.nba.com/watch"),
            BrowserShortcut("f1", "Formula 1", "https://www.formula1.com/"),
            BrowserShortcut("tod", "TOD Türkiye", "https://www.todtv.com.tr/"),
            BrowserShortcut("twitch", "Twitch", "https://www.twitch.tv/"),
            BrowserShortcut("pluto", "Pluto TV", "https://pluto.tv/")
        ]),
        ShortcutSection(title: "Sosyal ve Müzik", sites: [
            BrowserShortcut("instagram", "Instagram", "https://www.instagram.com/"),
            BrowserShortcut("tiktok", "TikTok", "https://www.tiktok.com/"),
            BrowserShortcut("spotify", "Spotify", "https://open.spotify.com/")
        ])
    ]
}

@MainActor
struct BrowserStartPage: View {
    @ObservedObject var favorites: BrowserFavorites
    let open: (URL) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4),
              count: dynamicTypeSize.isAccessibilitySize ? 2 : 4)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if !favorites.entries.isEmpty {
                    VStack(alignment: .leading, spacing: 24) {
                        heading(String(localized: "Favoriler"))
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            ForEach(favorites.entries) { bookmark in
                                let site = ShortcutSection.site(for: bookmark.url)
                                Button { open(bookmark.url) } label: {
                                    ShortcutTile(title: bookmark.title, site: site)
                                }
                                .accessibilityHint(bookmark.url.host ?? "")
                                .contextMenu {
                                    Button("Favorilerden çıkar", systemImage: "star.slash", role: .destructive) {
                                        favorites.remove(bookmark)
                                    }
                                }
                            }
                        }
                    }
                }
                Button { open(ShortcutSection.google.url) } label: {
                    HStack(spacing: 10) {
                        Image(uiImage: CarShortcutArtwork.image(for: ShortcutSection.google, size: 26))
                            .accessibilityHidden(true)
                        Text("Google").font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "arrow.up.right").foregroundStyle(CarPlayVideoTheme.accent)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .phonePanel(radius: 16)
                }
                .buttonStyle(PhonePressStyle())
                .accessibilityIdentifier("browser.shortcut.google")
                ForEach(ShortcutSection.directory) { section in
                    VStack(alignment: .leading, spacing: 24) {
                        heading(NSLocalizedString(section.title, comment: "Site category"))
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                            ForEach(section.sites) { site in
                                Button { open(site.url) } label: {
                                    ShortcutTile(title: site.name, site: site)
                                }
                                .accessibilityIdentifier("browser.shortcut.\(site.id)")
                                .contextMenu {
                                    let saved = favorites.contains(site.url)
                                    Button(saved ? "Favorilerden çıkar" : "Favorilere ekle",
                                           systemImage: saved ? "star.slash" : "star") {
                                        favorites.toggle(title: site.name, url: site.url)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 24)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("browser.home")
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }
}

@MainActor
private struct ShortcutTile: View {
    let title: String
    let site: BrowserShortcut?
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 11

    var body: some View {
        VStack(spacing: 6) {
            if let site {
                Image(uiImage: CarShortcutArtwork.image(for: site, size: 43))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 43, height: 43)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "globe")
                    .font(.title2)
                    .frame(width: 43, height: 43)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(size: labelSize))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}
