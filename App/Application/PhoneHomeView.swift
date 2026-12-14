import SwiftUI

struct PhoneHomeView: View {
    let openBrowser: () -> Void
    let openSite: (URL) -> Void
    let openLibrary: () -> Void
    let openCast: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var quickSites: [BrowserShortcut] {
        let catalog = [ShortcutSection.google] + ShortcutSection.directory.flatMap(\.sites)
        let featured = ["youtube", "google", "tv8", "nowtv"].compactMap { id in
            catalog.first { $0.id == id }
        }
        let remaining = catalog.filter { candidate in !featured.contains { $0.id == candidate.id } }
        return Array((featured + remaining).prefix(4))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                browserCard
                VStack(alignment: .leading, spacing: 14) {
                    sectionTitle("Hızlı erişim")
                    let count = dynamicTypeSize.isAccessibilitySize ? 2 : 4
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: count), spacing: 12) {
                        ForEach(quickSites) { site in
                            Button { openSite(site.url) } label: {
                                VStack(spacing: 8) {
                                    Image(uiImage: CarShortcutArtwork.image(for: site, size: 48))
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 48, height: 48)
                                        .accessibilityHidden(true)
                                    Text(site.name)
                                        .font(.caption.weight(.medium))
                                        .minimumScaleFactor(0.8)
                                }
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("discover.shortcut." + site.id)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 14) {
                    sectionTitle("İzleme araçları")
                    let size: GridItem.Size = dynamicTypeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 135)
                    LazyVGrid(columns: [GridItem(size, spacing: 12)], spacing: 12) {
                        NavigationLink {
                            IPTVPhoneView()
                        } label: {
                            PhoneActionCard(title: "IPTV", subtitle: "Kanal listeleri", symbol: "play.tv.fill", color: .cyan)
                        }
                        .accessibilityIdentifier("phone.iptv")

                        NavigationLink {
                            MediaLinkPhoneView()
                        } label: {
                            PhoneActionCard(title: "Bağlantı oynat", subtitle: "Video ve canlı yayın", symbol: "link", color: .orange)
                        }
                        .accessibilityIdentifier("phone.playLink")

                        Button(action: openCast) {
                            PhoneActionCard(title: "Yayınla", subtitle: "Ekran paylaşımı", symbol: "airplayvideo", color: CarPlayVideoTheme.accent)
                        }
                        .accessibilityIdentifier("phone.cast")

                        Button(action: openLibrary) {
                            PhoneActionCard(title: "Kaydedilenler", subtitle: "Medya kitaplığı", symbol: "folder.fill", color: .indigo)
                        }
                        .accessibilityIdentifier("phone.library")
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Label("Aracında dene", systemImage: "parkingsign.circle.fill")
                        .font(.headline)
                    Text("Video desteği araca ve bağlantıya göre değişir. Yalnızca park hâlindeyken kullan.")
                        .foregroundStyle(CarPlayVideoTheme.secondary)
                }
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .background(CarPlayVideoTheme.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(PhonePressStyle())
            .foregroundStyle(CarPlayVideoTheme.foreground)
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(CarPlayVideoTheme.background.ignoresSafeArea())
        .navigationTitle("CarPlayVideo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 7) {
                    Image("CarPlayVideoMark")
                        .resizable().scaledToFit()
                        .frame(width: 24, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityHidden(true)
                    Text("CarPlayVideo").font(.system(.title3, design: .rounded, weight: .bold))
                }
                .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(LocalizedStringKey(title))
            .font(.system(.title3, design: .rounded, weight: .bold))
            .accessibilityAddTraits(.isHeader)
    }

    private var browserCard: some View {
        Button(action: openBrowser) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Web’de ara,\nvideoları izle.")
                        .font(.system(.title2, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Label("Tarayıcıyı aç", systemImage: "arrow.up.right")
                        .font(.subheadline.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(CarPlayVideoTheme.background)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(CarPlayVideoTheme.accent, in: Capsule())
                }
                Spacer(minLength: 0)
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: "safari.fill")
                        .font(.system(size: 70))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(Color(red: 0.015, green: 0.20, blue: 0.15), CarPlayVideoTheme.accent)
                        .frame(width: 88, height: 88)
                        .background {
                            ForEach(1...4, id: \.self) { level in
                                Circle().stroke(CarPlayVideoTheme.accent.opacity(0.20), lineWidth: 1)
                                    .scaleEffect(0.87 + CGFloat(level) * 0.30)
                            }
                        }
                        .accessibilityHidden(true)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [Color(red: 0.054, green: 0.14, blue: 0.15),
                                        Color(red: 0.045, green: 0.29, blue: 0.21)],
                               startPoint: .bottomLeading, endPoint: .topTrailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(CarPlayVideoTheme.accent.opacity(0.2), lineWidth: 1)
            }
        }
        .accessibilityLabel("Tarayıcıyı aç")
        .accessibilityIdentifier("discover.browser")
    }
}

private struct PhoneActionCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                PhoneFeatureIcon(symbol: symbol, color: color)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(CarPlayVideoTheme.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(LocalizedStringKey(title)).font(.subheadline.bold())
                Text(LocalizedStringKey(subtitle)).font(.caption).foregroundStyle(CarPlayVideoTheme.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .phonePanel()
    }
}
