import SwiftUI

struct PhoneFavoritesView: View {
    @ObservedObject var favorites: BrowserFavorites
    let openSite: (URL) -> Void

    var body: some View {
        List {
            Section {
                NavigationLink {
                    IPTVPhoneView(initialFavoritesOnly: true)
                } label: {
                    HStack(spacing: 12) {
                        PhoneFeatureIcon(symbol: "star.fill", color: .yellow)
                        Text("Favori kanallar").font(.headline)
                    }
                    .padding(.vertical, 5)
                }
                .accessibilityIdentifier("phone.favoriteChannels")
            }
            Section("Siteler") {
                if favorites.entries.isEmpty {
                    ContentUnavailableView {
                        Label("Henüz favori site yok", systemImage: "star")
                    } description: {
                        Text("Tarayıcıdaki bir kısayola basılı tut ve “Favorilere ekle”yi seç.")
                    }
                    .accessibilityIdentifier("phone.favorites.empty")
                } else {
                    ForEach(favorites.entries) { bookmark in
                        Button { openSite(bookmark.url) } label: {
                            HStack(spacing: 12) {
                                if let site = ShortcutSection.site(for: bookmark.url) {
                                    Image(uiImage: CarShortcutArtwork.image(for: site, size: 40))
                                        .resizable().frame(width: 40, height: 40)
                                        .accessibilityHidden(true)
                                } else {
                                    PhoneFeatureIcon(symbol: "globe")
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(bookmark.title).foregroundStyle(.primary).lineLimit(2)
                                    Text(bookmark.url.host ?? "Web sitesi")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                        .accessibilityIdentifier("phone.favorite.site")
                        .swipeActions {
                            Button("Kaldır", role: .destructive) { favorites.remove(bookmark) }
                        }
                    }
                }
            }
        }
        .phoneListBackground()
        .navigationTitle("Favoriler")
        .navigationBarTitleDisplayMode(.inline)
    }
}
