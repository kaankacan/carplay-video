import Foundation
import Combine

@MainActor
final class IPTVStore: ObservableObject {
    static let shared = IPTVStore()
    @Published private(set) var playlists: [IPTVPlaylist] = []
    @Published private(set) var favoriteIDs = Set<String>()
    @Published private(set) var isLoading = false
    @Published var errorMessage: String? {
        willSet { retryTarget = nil }
    }
    @Published private(set) var statusMessage: String?

    // The view receives only a one-use token. A failed address (including any
    // query credentials) stays out of messages, logs and the saved library.
    private struct RetryTarget {
        let id: UUID
        let source: URL
        let replacing: UUID?
        let name: String
    }
    private var retryTarget: RetryTarget?
    var retryID: UUID? { retryTarget?.id }

    typealias Fetch = @Sendable (URL) async throws -> (Data, URL)
    private let fetch: Fetch?
    private let directory: URL
    private var task: Task<Void, Never>?
    private var operation: UUID?
    private var canSave = true
    @Published private(set) var isCommitting = false
    @Published private(set) var recentIDs: [String] = []
    private(set) var allChannels: [IPTVChannel] = []
    private var groupCache: [UUID: [String]] = [:]
    private var combinedGroups: [String] = []
    private(set) var catalogRevision = UUID()

    private struct Selections: Codable, Sendable {
        let favorites: Set<String>
        let recent: [String]
    }

    private struct Library: Sendable {
        let lists: [IPTVPlaylist]
        let merged: [IPTVChannel]
        let groups: [UUID: [String]]
        let combined: [String]
        let ids: Set<String>

        init(_ lists: [IPTVPlaylist]) throws {
            self.lists = lists
            if lists.count == 1, let list = lists.first {
                var unique = Set<String>()
                unique.reserveCapacity(list.channels.count)
                var names = Set<String>()
                for channel in list.channels {
                    guard unique.insert(channel.id).inserted else { throw MediaLinkError.storageUnavailable }
                    if !channel.group.isEmpty { names.insert(channel.group) }
                }
                let sorted = names.sorted()
                self.merged = list.channels
                self.ids = unique
                self.groups = [list.id: sorted]
                self.combined = sorted
                return
            }
            var ids = Set<String>()
            var merged: [IPTVChannel] = []
            var groups: [UUID: [String]] = [:]
            var combined = Set<String>()
            for list in lists {
                guard groups[list.id] == nil else { throw MediaLinkError.storageUnavailable }
                var names = Set<String>()
                var local = Set<String>()
                for channel in list.channels {
                    guard local.insert(channel.id).inserted else { throw MediaLinkError.storageUnavailable }
                    if !channel.group.isEmpty { names.insert(channel.group) }
                    if ids.insert(channel.id).inserted {
                        merged.append(channel)
                        if !channel.group.isEmpty { combined.insert(channel.group) }
                    }
                }
                groups[list.id] = names.sorted()
            }
            self.merged = merged
            self.ids = ids
            self.groups = groups
            self.combined = combined.sorted()
        }
    }

    init(directory: URL? = nil, fetch: Fetch? = nil) {
        self.fetch = fetch
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("IPTV", isDirectory: true)
        let folder = self.directory
        guard IPTVCatalogArchive.exists(in: folder) else { return }
        isLoading = true
        isCommitting = true
        Task { [weak self] in
            do {
                let (library, selections) = try await Task.detached(priority: .userInitiated) {
                    let snapshot = try IPTVCatalogArchive.read(from: folder)
                    for list in snapshot.playlists {
                        if let source = list.source { _ = try MediaLink.playlistURL(source.absoluteString) }
                        for start in stride(from: 0, to: list.channels.count, by: 256) {
                            let end = min(start + 256, list.channels.count)
                            try autoreleasepool {
                                for channel in list.channels[start..<end] {
                                    _ = try MediaLink.parse(channel.url.absoluteString)
                                }
                            }
                        }
                    }
                    let prefs = folder.appendingPathComponent("selections.json")
                    let selections = (try? JSONDecoder().decode(Selections.self, from: Data(contentsOf: prefs)))
                        ?? Selections(favorites: snapshot.favorites, recent: [])
                    return (try Library(snapshot.playlists), selections)
                }.value
                self?.apply(library, selections: selections)
            } catch {
                self?.canSave = false
                self?.errorMessage = String(localized: "Kanal kayıtları okunamadı. Mevcut dosyanı korumak için değişiklikler durduruldu.")
            }
            self?.isCommitting = false
            self?.isLoading = false
        }
    }

    private func apply(_ library: Library, selections: Selections) {
        catalogRevision = UUID()
        allChannels = library.merged
        groupCache = library.groups
        combinedGroups = library.combined
        favoriteIDs = selections.favorites.intersection(library.ids)
        recentIDs = Array(selections.recent.filter { library.ids.contains($0) }.prefix(10))
        playlists = library.lists
    }

    func groups(playlistID: UUID?) -> [String] {
        playlistID.flatMap { groupCache[$0] } ?? combinedGroups
    }

    func channelSource(_ playlistID: UUID?) -> [IPTVChannel] {
        playlistID.flatMap { id in playlists.first { $0.id == id }?.channels } ?? allChannels
    }

    func channels(query: String = "", group: String? = nil, favoritesOnly: Bool = false, playlistID: UUID? = nil) -> [IPTVChannel] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = channelSource(playlistID)
        if !favoritesOnly && group == nil && query.isEmpty { return source }
        return source.filter {
            (!favoritesOnly || favoriteIDs.contains($0.id)) &&
            (group == nil || $0.group == group) &&
            (query.isEmpty || $0.name.localizedStandardContains(query) || $0.group.localizedStandardContains(query))
        }
    }

    func toggleFavorite(_ channel: IPTVChannel) {
        var next = favoriteIDs
        if next.contains(channel.id) { next.remove(channel.id) } else { next.insert(channel.id) }
        saveSelections(Selections(favorites: next, recent: recentIDs))
    }

    func clearHistory() {
        saveSelections(Selections(favorites: favoriteIDs, recent: []))
    }

    func didPlay(_ id: String) {
        guard id != recentIDs.first else { return }
        let recent = [id] + Array(recentIDs.filter { $0 != id }.prefix(9))
        saveSelections(Selections(favorites: favoriteIDs, recent: recent))
    }

    private func saveSelections(_ selections: Selections) {
        guard canSave else { return }
        do {
            // Keep the small set of opaque IDs separate from the multi-megabyte catalog.
            let url = directory.appendingPathComponent("selections.json")
            try JSONEncoder().encode(selections).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if favoriteIDs != selections.favorites { favoriteIDs = selections.favorites }
            if recentIDs != selections.recent { recentIDs = selections.recent }
        } catch {
            errorMessage = MediaLinkError.storageUnavailable.localizedDescription
        }
    }

    func remove(_ playlist: IPTVPlaylist) {
        guard !isCommitting else { return }
        cancelImport()
        saveChanges(playlists.filter { $0.id != playlist.id })
    }

    func rename(_ playlist: IPTVPlaylist, to name: String) {
        let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !title.isEmpty, let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        var next = playlists
        next[index].name = title
        saveChanges(next)
    }

    func add(_ address: String, name: String = "") { load(address, replacing: nil, name: name) }
    func refresh(_ playlist: IPTVPlaylist) {
        guard let current = playlists.first(where: { $0.id == playlist.id }), let source = current.source else { return }
        load(source.absoluteString, replacing: current.id, name: current.name)
    }

    func retryImport(_ id: UUID) {
        guard !isLoading, !isCommitting, let target = retryTarget, target.id == id else { return }
        errorMessage = nil
        if let replacing = target.replacing {
            guard playlists.contains(where: { $0.id == replacing && $0.source == target.source }) else { return }
        }
        load(target.source.absoluteString, replacing: target.replacing, name: target.name)
    }

    func dismissRetry(_ id: UUID) {
        guard retryID == id else { return }
        errorMessage = nil
    }

    func addFile(_ url: URL) {
        importPlaylist(source: nil, replacing: nil, name: url.deletingPathExtension().lastPathComponent) {
            let reader = Task.detached(priority: .userInitiated) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try IPTVPlaylistParser.parse(file: url, source: nil,
                                                    validatePrefix: IPTVImportFailure.rejectWebPage)
            }
            return try await withTaskCancellationHandler {
                try await reader.value
            } onCancel: { reader.cancel() }
        }
    }

    func cancelImport() {
        guard !isCommitting else { return }
        if retryTarget != nil { errorMessage = nil }
        operation = nil
        task?.cancel()
        task = nil
        isLoading = false
    }

    private func load(_ address: String, replacing: UUID?, name: String) {
        guard !isCommitting else { return }
        let source: URL
        do { source = try MediaLink.playlistURL(address) }
        catch {
            cancelImport()
            statusMessage = nil
            errorMessage = (error as? MediaLinkError)?.localizedDescription ?? MediaLinkError.invalidURL.localizedDescription
            return
        }
        let fetch = self.fetch
        importPlaylist(source: source, replacing: replacing, name: name) {
            guard let fetch else { return try await IPTVPlaylistLoader.fetch(source) }
            let (data, finalURL) = try await fetch(source)
            try Task.checkCancellation()
            let parser = Task.detached(priority: .userInitiated) {
                try IPTVImportFailure.rejectWebPage(data)
                return try IPTVPlaylistParser.parse(data, source: finalURL)
            }
            return try await withTaskCancellationHandler { try await parser.value } onCancel: { parser.cancel() }
        }
    }

    private func importPlaylist(source: URL?, replacing: UUID?, name: String,
                                read: @escaping @Sendable () async throws -> IPTVDocument) {
        guard !isCommitting else { return }
        cancelImport()
        errorMessage = nil
        statusMessage = nil
        guard canSave else { errorMessage = MediaLinkError.storageUnavailable.localizedDescription; return }
        let existing = source.flatMap { link in playlists.first { $0.source == link }?.id }
        let id = replacing ?? existing ?? UUID()
        let ticket = UUID()
        operation = ticket
        PlaybackDiagnostics.record(.importing)
        isLoading = true
        task = Task { [weak self] in
            do {
                let document = try await read()
                guard let self, operation == ticket, !Task.isCancelled else { return }
                let channels: [IPTVChannel]
                switch document {
                case .channels(let entries): channels = entries
                case .hls(let url): channels = [IPTVChannel(name: name.isEmpty ? String(localized: "Canlı yayın") : name, url: url)]
                }
                let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                let defaultName = source.map(MediaLink.displayName(for:)) ?? "IPTV listesi"
                let list = IPTVPlaylist(id: id, name: String((title.isEmpty ? defaultName : title).prefix(80)),
                                        source: source, channels: channels, updated: Date())
                var next = playlists.filter { $0.id != id }
                next.insert(list, at: 0)
                if await persist(next) {
                    PlaybackDiagnostics.record(.saved)
                    statusMessage = channels.count.formatted() + String(localized: " kanal hazır.")
                }
            } catch is CancellationError {
                // Cancellation preserves the last successfully stored list.
            } catch let error as URLError where error.code == .cancelled {
                // URLSession may report cancellation before Task.checkCancellation.
            } catch {
                guard let self, operation == ticket, !Task.isCancelled else { return }
                if let source, let failure = IPTVImportFailure.classify(error) {
                    errorMessage = failure.localizedDescription
                    if failure.canRetry {
                        retryTarget = RetryTarget(id: ticket, source: source, replacing: replacing, name: name)
                    }
                } else if let failure = error as? MediaLinkError {
                    errorMessage = failure.localizedDescription
                } else if source == nil {
                    errorMessage = String(localized: "M3U dosyası açılamadı.")
                } else {
                    errorMessage = MediaLinkError.requestFailed.localizedDescription
                }
            }
            guard let self, operation == ticket else { return }
            isLoading = false
            operation = nil
            task = nil
        }
    }

    private func saveChanges(_ next: [IPTVPlaylist]) {
        guard !isLoading, !isCommitting else { return }
        errorMessage = nil
        statusMessage = nil
        isLoading = true
        isCommitting = true
        Task {
            _ = await persist(next)
            isLoading = false
        }
    }

    private func persist(_ lists: [IPTVPlaylist]) async -> Bool {
        isCommitting = true
        defer { isCommitting = false }
        guard canSave else { errorMessage = MediaLinkError.storageUnavailable.localizedDescription; return false }
        let directory = self.directory
        let snapshot = IPTVCatalogArchive(playlists: lists, favorites: favoriteIDs)
        do {
            let library = try await Task.detached(priority: .userInitiated) {
                let library = try Library(lists)
                try snapshot.save(in: directory)
                return library
            }.value
            apply(library, selections: Selections(favorites: favoriteIDs, recent: recentIDs))
            saveSelections(Selections(favorites: favoriteIDs, recent: recentIDs))
            return true
        } catch {
            errorMessage = MediaLinkError.storageUnavailable.localizedDescription
            return false
        }
    }
}

private final class IPTVRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, (try? MediaLink.playlistURL(url.absoluteString)) != nil,
              !(response.url?.scheme?.lowercased() == "https" && url.scheme?.lowercased() == "http") else {
            completionHandler(nil)
            return
        }
        var clean = request
        clean.httpShouldHandleCookies = false
        for field in ["Authorization", "Proxy-Authorization", "Cookie"] { clean.setValue(nil, forHTTPHeaderField: field) }
        completionHandler(clean)
    }
}

enum IPTVPlaylistLoader {
    static func fetch(_ url: URL) async throws -> IPTVDocument {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        // A raw live stream pasted as a playlist never goes idle or reaches EOF.
        configuration.timeoutIntervalForResource = 15 * 60
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: configuration, delegate: IPTVRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await withTaskCancellationHandler {
            var request = URLRequest(url: url)
            request.setValue("audio/x-mpegurl, application/vnd.apple.mpegurl, text/plain, */*;q=0.5", forHTTPHeaderField: "Accept")
            // Spool to a temporary file so compressed and chunked responses follow
            // the same incremental path as files picked on the phone.
            let (file, response) = try await session.download(for: request)
            return try consumeDownload(file, response: response)
        } onCancel: { session.invalidateAndCancel() }
    }

    /// Ownership of the temporary URL transfers here, even for a failed or cancelled import.
    static func consumeDownload(_ file: URL, response: URLResponse) throws -> IPTVDocument {
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw MediaLinkError.requestFailed }
        try IPTVImportFailure.validate(status: response.statusCode, mimeType: response.mimeType)
        guard let finalURL = response.url, (try? MediaLink.playlistURL(finalURL.absoluteString)) != nil else {
            throw MediaLinkError.requestFailed
        }
        return try IPTVPlaylistParser.parse(file: file, source: finalURL,
                                            validatePrefix: IPTVImportFailure.rejectWebPage)
    }
}
