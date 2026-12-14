import UIKit
import Combine

@MainActor
final class IPTVLibraryViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private let store: IPTVStore
    private let requestText: (String, @escaping (String?) -> Void) -> Void
    private let onPlay: (IPTVChannel) -> Void
    private var favoritesOnly: Bool
    private var query = ""
    private var group: String?
    private var playlistID: UUID?
    private var kind = IPTVBrowser.Kind.all
    private var showsAll = false
    private var sections: [IPTVGrid.Section] = []
    private var result = IPTVBrowser(recent: [], groups: [], channels: [])
    private var observation: AnyCancellable?
    private var filterTask: Task<Void, Never>?
    private var resetScroll = false
    // Reload only when the visible selection changes. In particular, recording
    // history while watching must not rebuild the collection under the player.
    private struct Filter: Equatable {
        let revision: UUID
        let playlist: UUID?
        let kind: IPTVBrowser.Kind
        let group: String?
        let query: String
        let all: Bool
        let favorites: Set<String>?
        let history: [String]
    }
    private var pending: Filter?
    private var menuRevision: UUID?
    private var menuSelection: UUID?
    private var expandedRecent = false
    private let contentInset: CGFloat = 7
    private var recentColumns = 4
    private var covered = false
    private var categoryOffset: CGPoint?
    private var restoreOffset: CGPoint?
    private lazy var grid: UICollectionView = {
        let layout = IPTVGrid()
        layout.section = { [weak self] index in
            guard let self, self.sections.indices.contains(index) else { return nil }
            return self.sections[index]
        }
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.isPrefetchingEnabled = false
        view.contentInsetAdjustmentBehavior = .never
        view.indicatorStyle = .white
        return view
    }()
    private let message = UILabel()
    private let empty = UILabel()
    private let search = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let favoriteButton = UIButton(type: .system)
    private let listButton = UIButton(type: .system)
    private let addButton = UIButton(type: .system)
    private let backButton = UIButton(type: .system)
    private let filters = UIStackView()
    private let all = UIButton(type: .system)
    private let live = UIButton(type: .system)
    private let movies = UIButton(type: .system)

    init(store: IPTVStore = .shared, favoritesOnly: Bool = false,
         requestText: @escaping (String, @escaping (String?) -> Void) -> Void,
         onPlay: @escaping (IPTVChannel) -> Void) {
        self.store = store
        self.favoritesOnly = favoritesOnly
        self.requestText = requestText
        self.onPlay = onPlay
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = CarDashboardPalette.ink
        view.accessibilityIdentifier = "iptv.library"
        configure(addButton, title: String(localized: "Liste ekle"), icon: "plus", id: "iptv.addPlaylist") { [weak self] in
            guard let self else { return }
            if store.isLoading { store.cancelImport(); return }
            requestText("IPTV liste bağlantısı") { [weak self] value in
                guard let self, let value else { return }
                self.playlistID = nil
                self.resetFilters()
                self.store.add(value)
            }
        }
        configure(search, title: String(localized: "Kanal veya film ara"), icon: "magnifyingglass", id: "iptv.search") { [weak self] in
            self?.requestText("Kanal veya film ara") { [weak self] value in
                guard let self, let value else { return }
                self.resetFilters()
                self.query = value
                self.reload(reset: true)
            }
        }
        search.contentHorizontalAlignment = .leading
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        search.setContentHuggingPriority(.init(249), for: .horizontal)
        addButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        configure(clearButton, title: "", icon: "xmark.circle.fill", id: "iptv.clearSearch") { [weak self] in
            self?.query = ""
            self?.reload(reset: true)
        }
        clearButton.accessibilityLabel = String(localized: "Aramayı temizle")
        configure(listButton, title: "", icon: "list.bullet", id: "iptv.lists") {}
        listButton.accessibilityLabel = String(localized: "Listeleri yönet")
        listButton.showsMenuAsPrimaryAction = true
        configure(backButton, title: "", icon: "chevron.backward", id: "iptv.groups") { [weak self] in
            guard let self else { return }
            group = nil
            showsAll = false
            restoreOffset = categoryOffset
            categoryOffset = nil
            reload(reset: true)
        }
        backButton.accessibilityLabel = String(localized: "Gruplara dön")
        let toolbar = UIStackView(arrangedSubviews: [backButton, search, clearButton, listButton, addButton])
        toolbar.spacing = 5
        for button in [backButton, clearButton, listButton] {
            let width = button.widthAnchor.constraint(equalToConstant: 36)
            width.priority = .init(999)
            width.isActive = true
        }
        for (button, value, title, icon, id) in [
            (all, IPTVBrowser.Kind.all, String(localized: "Tümü"), "square.grid.2x2", "all"),
            (live, .live, String(localized: "Canlı TV"), "antenna.radiowaves.left.and.right", "live"),
            (movies, .movies, String(localized: "Film / Dizi"), "film", "movies")
        ] {
            configure(button, title: title, icon: icon, id: "iptv." + id) { [weak self] in
                guard let self else { return }
                self.kind = value
                self.group = nil
                self.showsAll = false
                self.reload(reset: true)
            }
            filters.addArrangedSubview(button)
        }
        configure(favoriteButton, title: String(localized: "Favoriler"), icon: "star.fill", id: "iptv.favorites") { [weak self] in
            guard let self else { return }
            self.favoritesOnly.toggle()
            self.group = nil
            self.showsAll = false
            self.reload(reset: true)
        }
        filters.addArrangedSubview(favoriteButton)
        filters.distribution = .fillEqually
        filters.spacing = 5
        message.font = .systemFont(ofSize: 12, weight: .medium)
        message.textColor = .systemOrange
        message.numberOfLines = 2
        message.accessibilityIdentifier = "iptv.status"
        empty.textAlignment = .center
        empty.textColor = CarDashboardPalette.muted
        empty.font = .systemFont(ofSize: 14, weight: .medium)
        empty.numberOfLines = 4
        grid.backgroundColor = .clear
        grid.backgroundView = empty
        grid.accessibilityIdentifier = "iptv.channels"
        grid.register(IPTVChannelCell.self, forCellWithReuseIdentifier: "channel")
        grid.register(IPTVGroupCell.self, forCellWithReuseIdentifier: "group")
        grid.register(IPTVSectionTitle.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                      withReuseIdentifier: "heading")
        grid.dataSource = self
        grid.delegate = self
        let stack = UIStackView(arrangedSubviews: [toolbar, message, filters, grid])
        stack.axis = .vertical
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let height = filters.heightAnchor.constraint(equalToConstant: 32)
        height.priority = .init(999)
        NSLayoutConstraint.activate([
            height, toolbar.heightAnchor.constraint(equalToConstant: 36),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -contentInset)
        ])
        observation = store.objectWillChange.debounce(for: .milliseconds(35), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
        reload()
    }

    override func willMove(toParent parent: UIViewController?) {
        if parent == nil {
            observation = nil
            setPlaybackCover(true)
        }
        super.willMove(toParent: parent)
    }

    // The stack may not have assigned a width to its collection view on the
    // first layout pass. Use the host width and the same inset as the stack.
    private func historyColumns() -> Int {
        let width = floor(view.bounds.width - 2 * contentInset)
        return width > 0 ? IPTVGrid.columns(for: width, section: .recent) : recentColumns
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let columns = historyColumns()
        if columns != recentColumns {
            recentColumns = columns
            if sections.contains(.recent) { grid.reloadData() }
        }
    }

    func setPlaybackCover(_ active: Bool) {
        guard active != covered else { return }
        covered = active
        if active {
            if filterTask != nil { pending = nil }
            filterTask?.cancel()
            filterTask = nil
            for case let cell as IPTVChannelCell in grid.visibleCells { cell.stopArtwork() }
            grid.isUserInteractionEnabled = false
        } else {
            grid.isUserInteractionEnabled = true
            reload()
            if filterTask == nil {
                for case let cell as IPTVChannelCell in grid.visibleCells {
                    guard let path = grid.indexPath(for: cell), let channel = channel(at: path) else { continue }
                    cell.resumeArtwork(channel)
                }
            }
        }
    }

    private func resetFilters() {
        query = ""
        group = nil
        showsAll = false
        favoritesOnly = false
        kind = .all
    }

    private func reload(reset: Bool = false) {
        guard !covered else { return }
        if let playlistID, !store.playlists.contains(where: { $0.id == playlistID }) { self.playlistID = nil }
        if let group, !group.isEmpty, !store.groups(playlistID: playlistID).contains(group) { self.group = nil }
        let hasLibrary = !store.playlists.isEmpty
        filters.isHidden = !hasLibrary
        listButton.isHidden = !hasLibrary
        listButton.isEnabled = !store.isLoading
        clearButton.isHidden = query.isEmpty
        backButton.isHidden = group == nil && !showsAll
        search.configuration?.title = query.isEmpty ? String(localized: "Kanal veya film ara") : String(query.prefix(70))
        search.isEnabled = hasLibrary
        addButton.isEnabled = !store.isCommitting
        addButton.configuration?.title = store.isLoading ? (store.isCommitting ? String(localized: "Bekle") : String(localized: "İptal")) : String(localized: "Liste ekle")
        addButton.configuration?.image = UIImage(systemName: store.isLoading ? "hourglass" : "plus")
        select(addButton, active: !hasLibrary && !store.isLoading)
        select(all, active: kind == .all)
        select(live, active: kind == .live)
        select(movies, active: kind == .movies)
        select(favoriteButton, active: favoritesOnly)
        message.text = store.errorMessage ?? (store.isLoading ? String(localized: "Kitaplık güncelleniyor…") : nil)
        message.textColor = store.errorMessage == nil ? CarDashboardPalette.muted : .systemOrange
        message.isHidden = message.text == nil
        if menuRevision != store.catalogRevision || menuSelection != playlistID {
            updateLists()
            menuRevision = store.catalogRevision
            menuSelection = playlistID
        }
        if reset { expandedRecent = false }
        resetScroll = resetScroll || reset
        let favorites = favoritesOnly ? store.favoriteIDs : nil
        let overview = !showsAll && group == nil && query.isEmpty && !favoritesOnly
        let history = overview ? store.recentIDs : []
        let filter = Filter(revision: store.catalogRevision, playlist: playlistID, kind: kind,
                            group: group, query: query, all: showsAll, favorites: favorites, history: history)
        if filter == pending, !reset {
            for case let cell as IPTVChannelCell in grid.visibleCells {
                guard let path = grid.indexPath(for: cell), let channel = channel(at: path) else { continue }
                cell.updateFavorite(store.favoriteIDs.contains(channel.id))
            }
            updateEmptyState()
            return
        }
        filterTask?.cancel()
        pending = filter
        let source = store.channelSource(playlistID)
        grid.isUserInteractionEnabled = false
        let work = Task.detached(priority: .userInitiated) { [kind, group, query, showsAll] in
            try IPTVBrowser.browse(source, kind: kind, group: group, query: query,
                                   favorites: favorites, history: history, includeGroups: !showsAll)
        }
        filterTask = Task { [weak self] in
            let model = await withTaskCancellationHandler { try? await work.value } onCancel: { work.cancel() }
            guard let self, let model, !Task.isCancelled, !self.covered, self.pending == filter else { return }
            self.filterTask = nil
            self.grid.isUserInteractionEnabled = true
            self.display(model)
        }
    }

    private func updateEmptyState() {
        empty.text = store.isLoading ? "" : store.playlists.isEmpty
            ? String(localized: "Henüz kanal yok\nListe ekle ile bir M3U bağlantısı gir veya\niPhone’dan dosya seç.")
            : (favoritesOnly && store.favoriteIDs.isEmpty ? String(localized: "Yıldızla işaretlediğin kanallar burada görünür.") : String(localized: "Bu seçimde kanal bulunamadı."))
        empty.isHidden = !sections.isEmpty
    }

    private func display(_ model: IPTVBrowser) {
        result = model
        recentColumns = historyColumns()
        sections = []
        if !model.recent.isEmpty && !showsAll { sections.append(.recent) }
        if !model.channels.isEmpty {
            sections.append(!showsAll && !model.groups.isEmpty ? .groups : .channels)
        }
        updateEmptyState()
        grid.reloadData()
        if resetScroll {
            resetScroll = false
            grid.layoutIfNeeded()
            let maximum = max(0, grid.contentSize.height - grid.bounds.height)
            let target = min(maximum, max(0, restoreOffset?.y ?? 0))
            restoreOffset = nil
            grid.setContentOffset(CGPoint(x: 0, y: target), animated: false)
        }
    }

    private func chooseList(_ id: UUID?) {
        playlistID = id
        resetFilters()
        reload(reset: true)
    }

    private func updateLists() {
        var lists: [UIMenuElement] = [UIAction(title: String(localized: "Tüm listeler"), state: playlistID == nil ? .on : .off) { [weak self] _ in
            self?.chooseList(nil)
        }]
        for playlist in store.playlists {
            let show = UIAction(title: String(localized: "Kanalları göster"), state: playlistID == playlist.id ? .on : .off) { [weak self] _ in
                self?.chooseList(playlist.id)
            }
            let refresh = UIAction(title: String(localized: "Yenile"), image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in self?.store.refresh(playlist) }
            let rename = UIAction(title: String(localized: "Adını değiştir"), image: UIImage(systemName: "pencil")) { [weak self] _ in
                self?.requestText("Liste adı") { [weak self] value in
                    guard let value else { return }; self?.store.rename(playlist, to: value)
                }
            }
            let remove = UIAction(title: String(localized: "Listeyi kaldır"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                let alert = UIAlertController(title: String(localized: "Liste kaldırılsın mı?"), message: playlist.name, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "Vazgeç"), style: .cancel))
                alert.addAction(UIAlertAction(title: String(localized: "Kaldır"), style: .destructive) { [weak self] _ in self?.store.remove(playlist) })
                present(alert, animated: true)
            }
            let actions = playlist.source == nil ? [show, rename, remove] : [show, refresh, rename, remove]
            lists.append(UIMenu(title: playlist.name, children: actions))
        }
        listButton.menu = UIMenu(title: String(localized: "Kanal listeleri"), children: lists)
    }

    private func select(_ button: UIButton, active: Bool) {
        button.configuration?.baseBackgroundColor = active ? CarDashboardPalette.accent : CarDashboardPalette.surface
        button.configuration?.baseForegroundColor = active ? CarDashboardPalette.ink : .white
        button.accessibilityValue = active ? String(localized: "Açık") : String(localized: "Kapalı")
    }

    private func configure(_ button: UIButton, title: String, icon: String, id: String, action: @escaping () -> Void) {
        var config = UIButton.Configuration.filled()
        config.title = title.isEmpty ? nil : title
        config.image = UIImage(systemName: icon)
        config.preferredSymbolConfigurationForImage = .init(pointSize: 12, weight: .semibold)
        config.imagePadding = title.isEmpty ? 0 : 5
        config.baseBackgroundColor = CarDashboardPalette.surface
        config.baseForegroundColor = .white
        config.cornerStyle = .fixed
        config.background.cornerRadius = 11
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = .init(top: 2, leading: 7, bottom: 2, trailing: 7)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { value in
            var style = value
            style.font = .systemFont(ofSize: 12, weight: .semibold)
            return style
        }
        button.configuration = config
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.76
        button.accessibilityIdentifier = id
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard sections.indices.contains(section) else { return 0 }
        switch sections[section] {
        case .groups: return result.groups.count
        case .recent: return expandedRecent ? result.recent.count : min(result.recent.count, recentColumns)
        case .channels: return result.channels.count
        }
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "heading", for: indexPath)
        guard let heading = view as? IPTVSectionTitle, sections.indices.contains(indexPath.section) else { return view }
        let name = playlistID.flatMap { id in store.playlists.first { $0.id == id }?.name }
        switch sections[indexPath.section] {
        case .recent:
            let more = expandedRecent ? String(localized: "Daha az göster") : String(localized: "Tümünü göster")
            heading.set(symbol: "clock.arrow.circlepath", title: String(localized: "Son izlenenler"),
                        action: result.recent.count > recentColumns ? more : nil) { [weak self] in
                guard let self, self.sections.first == .recent else { return }
                self.expandedRecent.toggle()
                self.grid.reloadData()
            }
        case .groups:
            let title = name ?? String(localized: "Kategoriler")
            heading.set(symbol: "square.grid.2x2.fill", title: title + "  ·  " + result.channels.count.formatted() + String(localized: " kanal"))
        case .channels:
            let title = group.map { $0.isEmpty ? String(localized: "Diğer") : $0 } ?? name ?? (query.isEmpty ? String(localized: "Kanallar") : String(localized: "Sonuçlar"))
            heading.set(symbol: "play.tv.fill", title: title + "  ·  " + result.channels.count.formatted())
        }
        return view
    }

    private func channel(at indexPath: IndexPath) -> IPTVChannel? {
        guard sections.indices.contains(indexPath.section), sections[indexPath.section] != .groups else { return nil }
        let entries = sections[indexPath.section] == .recent ? result.recent : result.channels
        return entries.indices.contains(indexPath.item) ? entries[indexPath.item] : nil
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if let channel = channel(at: indexPath) {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "channel", for: indexPath)
            (cell as? IPTVChannelCell)?.configure(channel, isFavorite: store.favoriteIDs.contains(channel.id)) { [weak self] in
                self?.store.toggleFavorite(channel)
            }
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "group", for: indexPath)
        if result.groups.indices.contains(indexPath.item) {
            (cell as? IPTVGroupCell)?.configure(result.groups[indexPath.item])
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        guard !covered, let cell = cell as? IPTVChannelCell, let model = channel(at: indexPath) else { return }
        cell.resumeArtwork(model)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        (cell as? IPTVChannelCell)?.stopArtwork()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard !covered, filterTask == nil, sections.indices.contains(indexPath.section) else { return }
        if sections[indexPath.section] == .groups {
            guard result.groups.indices.contains(indexPath.item) else { return }
            categoryOffset = grid.contentOffset
            group = result.groups[indexPath.item].name
            showsAll = group == nil
            reload(reset: true)
        } else if let channel = channel(at: indexPath) {
            onPlay(channel)
        }
    }
}
