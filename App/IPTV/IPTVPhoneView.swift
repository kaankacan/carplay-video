import SwiftUI
import UniformTypeIdentifiers

struct IPTVPhoneView: View {
    @ObservedObject private var store: IPTVStore
    @State private var query = ""
    @State private var group: String?
    @State private var playlistID: UUID?
    @State private var scope: IPTVPhoneCatalog.Scope
    @State private var showsSearch = false
    @FocusState private var searchFocused: Bool
    @State private var showsCategories = false
    @State private var importsFile = false
    @State private var showsImport = false
    @State private var importURL = ""
    @State private var importName = ""
    @State private var chosen: IPTVChannel?
    @State private var playback: StreamPlayback?
    @State private var pendingRemoval: IPTVPlaylist?
    @State private var editing: IPTVPlaylist?
    @State private var newName = ""

    private var filter: IPTVPhoneCatalog.Filter {
        .init(revision: store.catalogRevision, query: query.trimmingCharacters(in: .whitespacesAndNewlines),
               group: group, playlistID: playlistID, scope: scope,
               favorites: scope == .favorites ? store.favoriteIDs : nil,
               history: group == nil && !showsSearch && scope != .favorites ? store.recentIDs : [])
    }

    @State private var catalog = IPTVPhoneCatalog()

    init(initialFavoritesOnly: Bool = false, store: IPTVStore? = nil) {
        self.store = store ?? .shared
        _scope = State(initialValue: initialFavoritesOnly ? .favorites : .all)
    }

    // Filter against one immutable snapshot. Never apply a result from an old
    // playlist after a search, replacement or cancellation.
    @MainActor
    private func filterChannels() async {
        let selection = filter
        guard selection != catalog.displayed else { return }
        if !selection.query.isEmpty {
            do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
        }
        let source = store.channelSource(selection.playlistID)
        let task = Task.detached(priority: .userInitiated) {
            try selection.browse(source)
        }
        let result = await withTaskCancellationHandler { try? await task.value } onCancel: { task.cancel() }
        guard !Task.isCancelled, selection == filter, let result else { return }
        catalog.apply(result, for: selection)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                channelList
                    .onChange(of: store.errorMessage) { _, error in
                        if error != nil { proxy.scrollTo("iptv.phone.header", anchor: .top) }
                    }
            }
        }
        .background(CarPlayVideoTheme.background.ignoresSafeArea())
        .task(id: filter) { await filterChannels() }
        .navigationTitle("IPTV")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.playlists.isEmpty {
                ToolbarItem(placement: .principal) { playlistMenu }
                ToolbarItemGroup(placement: .topBarTrailing) { importActions.labelStyle(.iconOnly) }
            }
        }
        .onChange(of: playlistID) { _, _ in group = nil; query = "" }
        .onChange(of: store.catalogRevision) { _, _ in
            if store.playlists.count < 2 || !store.playlists.contains(where: { $0.id == playlistID }) {
                playlistID = nil
            }
            group = nil
            showsCategories = false
        }
        .sheet(isPresented: $showsCategories) {
            IPTVPhoneCategories(groups: catalog.result.groups) { group = $0 }
        }
        .fileImporter(isPresented: $importsFile, allowedContentTypes: [
            UTType(filenameExtension: "m3u") ?? .plainText,
            UTType(filenameExtension: "m3u8") ?? .plainText
        ]) { result in
            switch result {
            case .success(let file): store.addFile(file)
            case .failure(let error):
                let failure = error as NSError
                if failure.domain != NSCocoaErrorDomain || failure.code != NSUserCancelledError {
                    store.errorMessage = String(localized: "M3U dosyası açılamadı.")
                }
            }
        }
        .sheet(isPresented: $showsImport, onDismiss: {
            // Covers both Cancel and a swipe to dismiss.
            importURL = ""
            importName = ""
        }) {
            NavigationStack {
                Form {
                    Section("Liste bağlantısı") {
                        TextField("https://…", text: $importURL)
                            .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .privacySensitive()
                            .accessibilityIdentifier("iptv.importURL")
                        TextField("Liste adı (isteğe bağlı)", text: $importName)
                    }
                    Text("M3U kanal listesi veya M3U8 yayın adresi ekleyebilirsin. Listen bu cihazda saklanır.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .phoneListBackground()
                .navigationTitle("Liste ekle")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { showsImport = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Ekle") {
                            store.add(importURL, name: importName)
                            importURL = ""; importName = ""; showsImport = false
                        }.disabled(store.isLoading || importURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        .confirmationDialog("Araç park hâlinde mi?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), titleVisibility: .visible) {
            if let channel = chosen {
                Button("Evet, video oynat") { playback = StreamPlayback(url: channel.url, title: channel.name, audioOnly: false, channelID: channel.id); chosen = nil }
                Button("Hayır, yalnızca ses") { playback = StreamPlayback(url: channel.url, title: channel.name, audioOnly: true, channelID: channel.id); chosen = nil }
            }
        }
        .confirmationDialog("Liste kaldırılsın mı?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }), titleVisibility: .visible) {
            if let list = pendingRemoval { Button("Kaldır", role: .destructive) { store.remove(list); pendingRemoval = nil } }
        }
        .alert("Liste adı", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Ad", text: $newName)
            Button("Kaydet") { if let list = editing { store.rename(list, to: newName) }; editing = nil }
            Button("Vazgeç", role: .cancel) { editing = nil }
        }
        .fullScreenCover(item: $playback) { item in
            StreamPlayerScreen(playback: item) {
                if playback?.id == item.id { playback = nil }
            }
            .ignoresSafeArea()
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Text("Kanallar")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("iptv.phone.channelsHeading")
                if !store.playlists.isEmpty && catalog.matchesPosition(filter) {
                    Text(catalog.result.channels.count.formatted())
                        .font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(CarPlayVideoTheme.accent)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(CarPlayVideoTheme.accent.opacity(0.13), in: Capsule())
                        .accessibilityIdentifier("iptv.phone.count")
                }
                Spacer(minLength: 0)
                Button {
                    showsSearch.toggle()
                    if !showsSearch { searchFocused = false; query = "" }
                } label: {
                    Image(systemName: showsSearch ? "xmark" : "magnifyingglass")
                        .font(.headline)
                        .foregroundStyle(showsSearch ? CarPlayVideoTheme.background : CarPlayVideoTheme.accent)
                        .frame(width: 44, height: 44)
                        .background(showsSearch ? CarPlayVideoTheme.accent : CarPlayVideoTheme.surface, in: Circle())
                }
                .accessibilityLabel(showsSearch ? String(localized: "Kanal aramasını kapat") : String(localized: "Kanal ara"))
                .accessibilityIdentifier("iptv.phone.search")
            }
            if showsSearch {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(CarPlayVideoTheme.secondary)
                    TextField("Kanal veya grup ara", text: $query)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($searchFocused)
                        .onSubmit { searchFocused = false }
                        .onAppear { searchFocused = true }
                        .accessibilityIdentifier("iptv.phone.searchQuery")
                    if !query.isEmpty {
                        Button { query = ""; searchFocused = true } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Aramayı temizle")
                    }
                }
                .padding(.leading, 14)
                .frame(minHeight: 46)
                .phonePanel(radius: 14)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var channelList: some View {
        List {
            VStack(alignment: .leading, spacing: 12) {
                status
                if store.playlists.isEmpty {
                    if !store.isLoading { emptyLibrary }
                } else {
                    filters
                    if let group {
                        Button { self.group = nil } label: {
                            HStack {
                                Text(group.isEmpty ? String(localized: "Diğer") : group)
                                    .lineLimit(2)
                                Spacer()
                                Image(systemName: "xmark.circle.fill")
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CarPlayVideoTheme.accent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .phonePanel(radius: 12)
                        }
                        .accessibilityHint("Gruplara dön")
                        .accessibilityIdentifier("iptv.phone.clearGroup")
                    }
                    if !catalog.matchesPosition(filter) {
                        ProgressView("Kanallar aranıyor…")
                            .frame(maxWidth: .infinity).padding(.vertical, 18)
                    } else if catalog.result.channels.isEmpty {
                        emptySelection
                    } else if !showsSearch && group == nil {
                        if !catalog.result.recent.isEmpty { recent }
                        if !catalog.result.groups.isEmpty { categories }
                        if !catalog.result.groups.isEmpty || !catalog.result.recent.isEmpty {
                            Text("Tüm kanallar").font(.headline).accessibilityAddTraits(.isHeader)
                        }
                    }
                }
            }
            .id("iptv.phone.header")
            .buttonStyle(PhonePressStyle())
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if catalog.matchesPosition(filter) && !store.playlists.isEmpty {
                // List reuses offscreen rows. Bound the number of identifiers it
                // must diff on first display, even for a six-figure channel list.
                ForEach(catalog.visible) { channel in
                    IPTVPhoneChannelRow(channel: channel, favorite: store.favoriteIDs.contains(channel.id),
                                        play: { choose(channel) }, toggle: { store.toggleFavorite(channel) })
                        .listRowInsets(EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .onAppear {
                            if catalog.canAdvance(after: channel.id) { catalog.advance() }
                        }
                }
            }
        }
        .listStyle(.plain)
        .phoneListBackground()
        .scrollDismissesKeyboard(.interactively)
    }

    private func choose(_ channel: IPTVChannel) {
        guard chosen == nil, playback == nil, catalog.matchesPosition(filter) else { return }
        searchFocused = false
        chosen = channel
    }

    private var filters: some View {
        let count = typeSize.isAccessibilitySize ? 2 : 4
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: count)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(IPTVPhoneCatalog.Scope.allCases, id: \.rawValue) { item in
                let active = scope == item
                Button { scope = item; group = nil } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon)
                            .font(.subheadline.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(.caption.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.86)
                    }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .foregroundStyle(active ? CarPlayVideoTheme.background : CarPlayVideoTheme.foreground)
                    .background(active ? CarPlayVideoTheme.accent : CarPlayVideoTheme.surface,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("iptv.phone.filter." + item.rawValue)
            }
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Son izlenenler").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    Button("Son izlenenleri temizle", systemImage: "trash", role: .destructive) { store.clearHistory() }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Seçenekler")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(catalog.result.recent) { channel in
                        Button { choose(channel) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                IPTVChannelLogo(channel: channel)
                                    .frame(width: 112, height: 60)
                                    .accessibilityHidden(true)
                                Text(channel.name).lineLimit(1).font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(CarPlayVideoTheme.foreground)
                            .frame(width: 112, alignment: .leading)
                        }
                        .accessibilityIdentifier("iptv.phone.recent." + channel.id)
                    }
                }
            }
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private var categories: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { showsCategories = true } label: {
                HStack {
                    Text("Kategoriler").font(.headline).foregroundStyle(CarPlayVideoTheme.foreground)
                    Spacer()
                    Text((catalog.result.groups.count - 1).formatted()).font(.subheadline.bold())
                    Image(systemName: "chevron.forward").font(.caption.bold())
                }
                .foregroundStyle(CarPlayVideoTheme.accent)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("iptv.phone.categories")
            let size: GridItem.Size = typeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 136)
            LazyVGrid(columns: [GridItem(size, spacing: 8)], spacing: 8) {
                ForEach(catalog.result.groups.dropFirst().prefix(4), id: \.name) { category in
                    Button { group = category.name } label: {
                        HStack(spacing: 6) {
                            Text(category.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(CarPlayVideoTheme.foreground)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Text(category.count.formatted())
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(CarPlayVideoTheme.accent)
                                .fixedSize()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .frame(minHeight: 48)
                        .phonePanel(radius: 12)
                    }
                }
            }
        }
    }

    private var playlistMenu: some View {
        let active = store.playlists.count == 1 ? store.playlists.first : store.playlists.first(where: { $0.id == playlistID })
        return Menu {
            if store.playlists.count > 1 {
                Picker("Liste", selection: $playlistID) {
                    Text("Tüm listeler").tag(UUID?.none)
                    ForEach(store.playlists) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            Section("Listeleri yönet") {
                ForEach(store.playlists) { list in
                    Menu {
                        if list.source != nil {
                            Button("Yenile", systemImage: "arrow.clockwise") { store.refresh(list) }
                        }
                        Button("Adını değiştir", systemImage: "pencil") { newName = list.name; editing = list }
                        Button("Kaldır", systemImage: "trash", role: .destructive) { pendingRemoval = list }
                    } label: {
                        Text(list.name + " · " + list.channels.count.formatted())
                    }
                    .disabled(store.isLoading)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(active?.name ?? String(localized: "Tüm listeler")).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: 180, minHeight: 44)
        }
        .accessibilityHint("Listeleri yönet")
        .accessibilityIdentifier("iptv.phone.playlists")
    }

    private var importActions: some View {
        Group {
            Button { showsImport = true } label: { Label("IPTV listesi ekle", systemImage: "plus.circle.fill") }
                .accessibilityIdentifier("iptv.addPlaylist")
            Button { importsFile = true } label: { Label("M3U dosyası seç", systemImage: "folder") }
                .accessibilityIdentifier("iptv.importFile")
        }
        .disabled(store.isLoading)
    }

    @ViewBuilder private var status: some View {
        if store.isLoading {
            HStack {
                ProgressView()
                Text(store.isCommitting ? String(localized: "Kitaplık güncelleniyor…") : String(localized: "Liste alınıyor…"))
                Spacer()
                if !store.isCommitting { Button("İptal") { store.cancelImport() } }
            }
        }
        if let error = store.errorMessage {
            VStack(alignment: .leading, spacing: 8) {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("iptv.phone.importError")
                if let id = store.retryID, !store.isLoading {
                    HStack(spacing: 14) {
                        Button {
                            store.retryImport(id)
                        } label: {
                            Label("Yeniden dene", systemImage: "arrow.clockwise")
                                .foregroundStyle(CarPlayVideoTheme.accent)
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("iptv.phone.retryImport")
                        Spacer(minLength: 0)
                        Button("Vazgeç") { store.dismissRetry(id) }
                            .foregroundStyle(CarPlayVideoTheme.secondary)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("iptv.phone.dismissRetry")
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .phonePanel(radius: 14)
        } else if let message = store.statusMessage, !store.isLoading {
            Label(message, systemImage: "checkmark.circle")
                .foregroundStyle(CarPlayVideoTheme.accent).font(.footnote)
        }
    }

    private var emptyLibrary: some View {
        VStack(alignment: .leading, spacing: 15) {
            PhoneFeatureIcon(symbol: "play.tv.fill", color: .cyan)
            Text("Henüz kanal yok").font(.title3.bold())
            Text("Sağlayıcının M3U bağlantısını ekle veya bir dosya seç. Listelerin araç ekranında da görünür.")
                .font(.subheadline).foregroundStyle(CarPlayVideoTheme.secondary)
            importActions
                .font(.headline)
                .foregroundStyle(CarPlayVideoTheme.accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .padding(18)
        .phonePanel()
    }

    private var emptySelection: some View {
        VStack(spacing: 12) {
            Image(systemName: scope == .favorites ? "star" : "magnifyingglass")
                .font(.title2).foregroundStyle(CarPlayVideoTheme.accent)
            if scope == .favorites && store.favoriteIDs.isEmpty {
                Text("Yıldızla işaretlediğin kanallar burada görünür.")
            } else {
                Text("Bu filtreye uygun kanal yok.")
            }
            Button("Tüm kanallar") { query = ""; scope = .all; group = nil; searchFocused = false }
                .frame(minHeight: 44).foregroundStyle(CarPlayVideoTheme.accent)
        }
        .font(.subheadline)
        .foregroundStyle(CarPlayVideoTheme.secondary)
        .multilineTextAlignment(.center)
        .padding(20)
        .frame(maxWidth: .infinity)
        .phonePanel()
    }
}

private extension IPTVPhoneCatalog.Scope {
    var title: LocalizedStringKey {
        switch self {
        case .all: return "Tümü"
        case .live: return "Canlı TV"
        case .movies: return "Film / Dizi"
        case .favorites: return "Favoriler"
        }
    }
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .live: return "antenna.radiowaves.left.and.right"
        case .movies: return "film.fill"
        case .favorites: return "star.fill"
        }
    }
}

private struct IPTVPhoneChannelRow: View {
    let channel: IPTVChannel
    let favorite: Bool
    let play: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: play) {
                HStack(spacing: 12) {
                    IPTVChannelLogo(channel: channel)
                        .frame(width: 66, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(channel.name).font(.body.weight(.medium)).lineLimit(2)
                            .foregroundStyle(CarPlayVideoTheme.foreground)
                        if !channel.group.isEmpty {
                            Text(channel.group).font(.caption).lineLimit(1)
                                .foregroundStyle(CarPlayVideoTheme.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("iptv.phone.channel." + channel.id)
            Button(action: toggle) {
                Image(systemName: favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? Color.yellow : CarPlayVideoTheme.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(favorite ? String(localized: "Favorilerden kaldır") : String(localized: "Favorilere ekle"))
            .accessibilityIdentifier("iptv.favorite." + channel.id)
        }
        .buttonStyle(PhonePressStyle())
        .padding(.vertical, 8).padding(.leading, 9).padding(.trailing, 4)
        .phonePanel(radius: 15)
    }
}

private struct IPTVPhoneCategories: View {
    let groups: [IPTVBrowser.Group]
    let select: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [IPTVBrowser.Group] = []
    @State private var searched = ""

    var body: some View {
        NavigationStack {
            List(query.isEmpty ? groups : results, id: \.name) { item in
                Button {
                    select(item.name)
                    dismiss()
                } label: {
                    HStack {
                        Text(item.title).foregroundStyle(CarPlayVideoTheme.foreground)
                        Spacer()
                        Text(item.count.formatted())
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(CarPlayVideoTheme.accent)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
            }
            .phoneListBackground()
            .navigationTitle("Kategoriler")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
            }
            .overlay {
                if !query.isEmpty && results.isEmpty && searched == query {
                    ContentUnavailableView.search(text: query)
                }
            }
            .searchable(text: $query, prompt: "Kategori ara")
            .task(id: query) {
                results = []
                searched = ""
                guard !query.isEmpty else { return }
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
                let task = Task.detached(priority: .userInitiated) { [groups] in
                    try groups.filter {
                        try Task.checkCancellation()
                        return $0.name != nil && $0.title.localizedStandardContains(term)
                    }
                }
                let matches = await withTaskCancellationHandler { try? await task.value } onCancel: { task.cancel() }
                if let matches, !Task.isCancelled { results = matches; searched = query }
            }
        }
        .preferredColorScheme(.dark)
        .tint(CarPlayVideoTheme.accent)
    }
}

struct MediaLinkPhoneView: View {
    @State private var address = ""
    @State private var title = ""
    @State private var audioOnly = false
    @State private var error: String?
    @State private var pendingURL: URL?
    @State private var confirmsPark = false
    @State private var playback: StreamPlayback?

    var body: some View {
        Form {
            Section("Yayın bağlantısı") {
                TextField("https://… veya rtsp://…", text: $address)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("mediaLink.url")
                TextField("Başlık (isteğe bağlı)", text: $title)
                Toggle("Yalnızca ses", isOn: $audioOnly).accessibilityIdentifier("mediaLink.audioOnly")
            }
            Section {
                Button {
                    do {
                        error = nil
                        let url = try MediaLink.parse(address)
                        if audioOnly { start(url, audio: true) }
                        else { pendingURL = url; confirmsPark = true }
                    } catch {
                        self.error = (error as? MediaLinkError)?.localizedDescription ?? MediaLinkError.invalidURL.localizedDescription
                    }
                } label: { Label("Bağlantıyı oynat", systemImage: "play.circle.fill") }
                .accessibilityIdentifier("mediaLink.play")
                .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let error { Text(error).foregroundStyle(.orange).accessibilityIdentifier("mediaLink.error") }
            } footer: {
                Text("MP4, MOV, MKV, M3U8 ve RTMP/RTSP yayınları. Oynatma, yayının kullandığı kodeğe ve erişim iznine bağlıdır. Kanal listesi için IPTV bölümünü kullan.")
            }
        }
        .phoneListBackground()
        .navigationTitle("Bağlantı oynat")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Araç park halinde mi?", isPresented: $confirmsPark, titleVisibility: .visible) {
            Button("Evet, video oynat") { if let pendingURL { start(pendingURL, audio: false) } }
            Button("Hayır, yalnızca ses") { if let pendingURL { start(pendingURL, audio: true) } }
        }
        .fullScreenCover(item: $playback) { item in
            StreamPlayerScreen(playback: item) {
                if playback?.id == item.id { playback = nil }
            }
            .ignoresSafeArea()
        }
    }

    private func start(_ url: URL, audio: Bool) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        playback = StreamPlayback(url: url, title: name.isEmpty ? MediaLink.displayName(for: url) : name, audioOnly: audio)
        pendingURL = nil
    }
}
