import CarPlay
import Combine
import UIKit

@available(iOS 27.0, *)
@MainActor
final class CarVideoSceneDelegate: CarAudioSceneDelegate {}

@MainActor
final class CarBrowser: NSObject, CPSearchTemplateDelegate, CPInterfaceControllerDelegate {
    static let youTubeHomeURL = URL(string: "https://m.youtube.com/")!
    static let examplePageURL = URL(string: "https://www.w3.org/History/19921103-hypertext/hypertext/WWW/TheProject.html")!
    private let mode: () -> CarSessionMode
    private let supportsVideo: () -> Bool
    private let handoff: ParkedBrowserHandoff
    private let owner = UUID()
    private lazy var webReader = CarWebReader(
        isParked: { [weak self] in self?.mode() == .parked },
        supportsVideo: { [weak self] in self?.supportsVideo() ?? false },
        openMedia: { [weak self] url in self?.selectAddress(url, title: url.lastPathComponent) }
    )
    private lazy var addressEntry = CarAddressEntry(canUse: { [weak self] template in
        guard let self else { return false }
        return self.mode() == .parked && self.controller?.topTemplate === template
    }, supportsVideo: { [weak self] in self?.supportsVideo() ?? false }, open: { [weak self] url in
        self?.selectAddress(url, title: url.lastPathComponent)
    })
    private var controller: CPInterfaceController?
    private var currentQuery = ""
    private var pendingSearch: Task<Void, Never>?
    private var favoritesUpdates: AnyCancellable?
    private var libraryUpdates: AnyCancellable?
    private var carPlayback: AnyCancellable?
    private weak var browserTemplate: CPListTemplate?
    private weak var youtubeTemplate: CPListTemplate?
    private let search = CarYouTubeSearch()
    private weak var player: CarVideoPlayer?

    init(mode: @escaping () -> CarSessionMode, supportsVideo: @escaping () -> Bool = { false },
         handoff: ParkedBrowserHandoff? = nil) {
        self.mode = mode
        self.supportsVideo = supportsVideo
        self.handoff = handoff ?? .shared
        super.init()
    }

    func attachBrowser(controller: CPInterfaceController, player: CarVideoPlayer) {
        self.controller = controller
        controller.delegate = self
        self.player = player
        favoritesUpdates = BrowserFavorites.shared.$entries.sink { [weak self] entries in
            guard let self, let template = self.browserTemplate else { return }
            template.updateSections(self.browserSections(entries))
        }
        libraryUpdates = MediaLibrary.shared.$items.sink { [weak self] items in
            guard let self, let template = self.youtubeTemplate else { return }
            template.updateSections(self.youtubeSections(items))
        }
        carPlayback = NotificationCenter.default.publisher(for: CarVideoPlayer.willTakePlayback)
            .sink { [weak self] _ in
                guard let self else { return }
                self.handoff.cancel(from: self.owner)
            }
    }

    func makeBrowserRow() -> CPListItem {
        let browser = CPListItem(text: "Tarayıcı", detailText: "Web sayfalarını oku, bağlantıları aç",
                                 image: UIImage(systemName: "safari"))
        browser.handler = { [weak self] _, done in
            defer { done() }
            guard let self, self.mode() == .parked else { return }
            let template = self.makeBrowserTemplate(favorites: BrowserFavorites.shared.entries)
            self.browserTemplate = template
            self.controller?.pushTemplate(template, animated: true, completion: nil)
        }
        return browser
    }

    func makeBrowserTemplate(favorites: [BrowserBookmark]) -> CPListTemplate {
        CPListTemplate(title: "Tarayıcı", sections: browserSections(favorites))
    }

    private func browserSections(_ favorites: [BrowserBookmark]) -> [CPListSection] {
        guard mode() == .parked else { return [] }
        var shortcuts: [CPListItem] = []
        if #available(iOS 27.0, *) {
            let address = CPListItem(text: "Adres gir", detailText: "Web adresi veya doğrudan medya bağlantısı",
                                     image: UIImage(systemName: "link"))
            address.handler = { [weak self] _, done in
                defer { done() }
                guard let self, self.mode() == .parked else { return }
                self.controller?.pushTemplate(self.addressEntry.makeTemplate(), animated: true, completion: nil)
            }
            shortcuts.append(address)
        }
        shortcuts.append(addressRow(url: Self.examplePageURL, title: "Örnek site", image: UIImage(systemName: "globe")))
        shortcuts.append(addressRow(url: Self.youTubeHomeURL, title: "YouTube", image: UIImage(systemName: "play.rectangle")))
        var sections = [CPListSection(items: shortcuts)]
        let rows = favorites.prefix(max(0, CPListTemplate.maximumItemCount - shortcuts.count)).map { bookmark in
            addressRow(url: bookmark.url, title: bookmark.title)
        }
        if !rows.isEmpty { sections.append(CPListSection(items: rows, header: "Favoriler", sectionIndexTitle: nil)) }
        return sections
    }

    private func addressRow(url: URL, title: String, image: UIImage? = nil) -> CPListItem {
        let target = CarAddressDestination(url: url, supportsVideo: supportsVideo())
        let row = CPListItem(text: title, detailText: target.title, image: image)
        row.userInfo = url
        target.configurePlayback(on: row)
        row.handler = { [weak self] _, done in
            defer { done() }
            self?.selectAddress(url, title: title)
        }
        return row
    }

    func makeYouTubeMenuRow() -> CPListItem {
        let row = CPListItem(text: "YouTube", detailText: "iPhone · CarPlayVideo", image: UIImage(systemName: "iphone"))
        row.handler = { [weak self] _, done in
            defer { done() }
            guard let self, self.mode() == .parked else { return }
            MediaLibrary.shared.drainInbox()
            let template = self.makeYouTubeTemplate(items: MediaLibrary.shared.items)
            self.youtubeTemplate = template
            self.controller?.pushTemplate(template, animated: true, completion: nil)
        }
        return row
    }

    func makeYouTubeTemplate(items: [MediaItem]) -> CPListTemplate {
        CPListTemplate(title: "YouTube · iPhone", sections: youtubeSections(items))
    }

    private func makeSearchRow() -> CPListItem {
        let row = CPListItem(text: String(localized: "YouTube’da ara"), detailText: nil, image: UIImage(systemName: "magnifyingglass"))
        row.handler = { [weak self] _, done in
            self?.showSearch()
            done()
        }
        return row
    }

    private func youtubeSections(_ items: [MediaItem]) -> [CPListSection] {
        guard mode() == .parked else { return [] }
        var shortcuts = [youTubeRow(url: Self.youTubeHomeURL, title: "YouTube", detail: "iPhone · CarPlayVideo")]
        if #available(iOS 27.0, *) { shortcuts.append(makeSearchRow()) }
        var sections = [CPListSection(items: shortcuts)]
        let availableRows = CPListTemplate.maximumItemCount - shortcuts.count
        guard availableRows > 0 else { return sections }
        var saved: [CPListItem] = []
        for item in items where item.kind == .youtube {
            guard let input = try? MediaInput.parse(item.source), case .youtube = input else { continue }
            saved.append(youTubeRow(url: input.url, title: item.title, detail: "YouTube"))
            if saved.count == availableRows { break }
        }
        if !saved.isEmpty {
            sections.append(CPListSection(items: saved, header: String(localized: "Kitaplık"), sectionIndexTitle: nil))
        }
        return sections
    }

    // Only the template fallback needs the iPhone handoff. The parked window
    // has its own WebKit browser. Neither path supplies a native audio item.
    private func youTubeRow(url: URL, title: String, detail: String) -> CPListItem {
        let row = CPListItem(text: title, detailText: detail, image: UIImage(systemName: "iphone"))
        row.userInfo = url
        row.handler = { [weak self] _, done in
            defer { done() }
            guard let self, self.mode() == .parked, self.handoff.carMode == .parked,
                  self.handoff.request(url, from: self.owner) else { return }
            self.showMessage(String(localized: "Devam etmek için iPhone’da CarPlayVideo’yu aç."))
        }
        return row
    }

    func cancelBrowserActions() {
        webReader.cancel()
        pendingSearch?.cancel()
        pendingSearch = nil
        addressEntry.invalidate()
        browserTemplate = nil
        youtubeTemplate = nil
        currentQuery = ""
    }

    func disconnect() {
        cancelBrowserActions()
        handoff.disconnectCar(owner)
        favoritesUpdates = nil
        libraryUpdates = nil
        carPlayback = nil
        if controller?.delegate === self { controller?.delegate = nil }
        controller = nil
        player = nil
    }

    func templateDidDisappear(_ aTemplate: CPTemplate, animated: Bool) {
        if let controller { webReader.didDisappear(aTemplate, on: controller) }
    }

    private func showSearch() {
        guard #available(iOS 27.0, *), mode() == .parked else { return }
        let template = CPSearchTemplate()
        template.delegate = self
        currentQuery = ""
        controller?.pushTemplate(template, animated: true, completion: nil)
    }

    func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText text: String,
                        completionHandler: @escaping ([CPListItem]) -> Void) {
        guard mode() == .parked else { completionHandler([]); return }
        currentQuery = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !currentQuery.isEmpty else { completionHandler([]); return }
        let submit = CPListItem(text: String(localized: "YouTube’da ara"), detailText: currentQuery)
        submit.userInfo = currentQuery
        completionHandler([submit])
    }

    func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                        completionHandler: @escaping () -> Void) {
        completionHandler()
        if let query = item.userInfo as? String, query == currentQuery { submit(query, from: searchTemplate) }
    }

    func searchTemplateSearchButtonPressed(_ searchTemplate: CPSearchTemplate) {
        if !currentQuery.isEmpty { submit(currentQuery, from: searchTemplate) }
    }

    private func submit(_ query: String, from template: CPSearchTemplate) {
        guard mode() == .parked, let controller, controller.topTemplate === template else { return }
        pendingSearch?.cancel()
        let results = CPListTemplate(title: query, sections: [statusSection("Aranıyor…")])
        controller.pushTemplate(results, animated: true) { [weak self, weak results] success, _ in
            guard success, let self, let results, self.mode() == .parked,
                  self.controller?.topTemplate === results else { return }
            self.pendingSearch = Task { @MainActor [weak self, weak results] in
                guard let self, let results else { return }
                do {
                    let matches = try await self.search.search(query)
                    guard !Task.isCancelled, self.controller?.templates.contains(where: { $0 === results }) == true else { return }
                    let rows = matches.prefix(CPListTemplate.maximumItemCount).map { video in
                        self.youTubeRow(url: video.watchURL, title: video.title, detail: video.channel)
                    }
                    results.updateSections([rows.isEmpty ? self.statusSection(String(localized: "Video bulunamadı"))
                                                          : CPListSection(items: rows)])
                } catch {
                    guard !Task.isCancelled else { return }
                    results.updateSections([self.statusSection(error.localizedDescription)])
                }
            }
        }
    }

    private func statusSection(_ text: String) -> CPListSection {
        let row = CPListItem(text: text, detailText: nil)
        row.isEnabled = false
        return CPListSection(items: [row])
    }

    private func selectAddress(_ url: URL, title: String) {
        guard mode() == .parked else { return }
        let target = CarAddressDestination(url: url, supportsVideo: supportsVideo())
        if target == .webPage {
            if let controller { webReader.open(url, on: controller) }
            return
        }
        player?.play(url: url, title: title, mediaType: target == .video ? .video : .audio) {
            [weak self] in self?.showMessage($0)
        }
    }

    func updatePhoneHandoffMode(_ newMode: CarSessionMode) {
        handoff.updateCar(owner, mode: newMode)
    }

    private func showMessage(_ message: String) {
        guard let controller, controller.presentedTemplate == nil else { return }
        let dismiss = CPAlertAction(title: "Tamam", style: .default) { [weak controller] _ in
            controller?.dismissTemplate(animated: true, completion: nil)
        }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [dismiss])
        controller.presentTemplate(alert, animated: true, completion: nil)
    }
}
