import Combine
import Foundation

enum MediaKind: String, Codable, Sendable {
    case youtube, stream, file
}

struct MediaItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    let kind: MediaKind
    let youtubeID: String?
    let source: String
    var position: Double

    var isAudio: Bool {
        guard kind == .stream, let url = URL(string: source) else { return false }
        return MediaInput.isAudioURL(url)
    }
}

@MainActor
final class MediaLibrary: ObservableObject {
    static let shared = MediaLibrary()
    @Published private(set) var items: [MediaItem] = []
    @Published var errorMessage: String?
    private let directory: URL
    private var canSave = true
    private var processedShares: Set<UUID> = []
    private struct Snapshot: Codable {
        let items: [MediaItem]
        let processedShares: Set<UUID>
    }
    private static let demoID = UUID(uuidString: "DDFF83DE-D80B-4F0F-919F-D2F3C92BA560")!
    private var index: URL { directory.appendingPathComponent("library.json") }
    private var files: URL { directory.appendingPathComponent("Videos", isDirectory: true) }

    init(directory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.directory = directory ?? support.appendingPathComponent("CarPlayVideo", isDirectory: true)
        do {
            let data = try Data(contentsOf: index)
            if let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
                items = snapshot.items
                processedShares = snapshot.processedShares
            } else {
                items = try JSONDecoder().decode([MediaItem].self, from: data)
            }
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            // The first save creates the library.
        } catch {
            canSave = false
            errorMessage = MediaInputError.libraryUnavailable.localizedDescription
        }
    }

    @discardableResult
    func addLink(_ raw: String) throws -> MediaItem {
        var next = items
        let item = try insertLink(raw, suggestedTitle: MediaInput.suggestedTitle(from: raw), into: &next)
        try save(next)
        return item
    }

    @discardableResult
    private func insertLink(_ raw: String, suggestedTitle: String?, into next: inout [MediaItem]) throws -> MediaItem {
        let input = try MediaInput.parse(raw)
        let link = input.url
        if let existing = next.firstIndex(where: { $0.kind != .file && $0.source == link.absoluteString }) {
            let item = next.remove(at: existing)
            next.insert(item, at: 0)
            return item
        }
        let item: MediaItem
        switch input {
        case .youtube(let id):
            item = MediaItem(id: UUID(), title: suggestedTitle ?? "YouTube · \(id)", kind: .youtube, youtubeID: id,
                             source: link.absoluteString, position: 0)
        case .stream:
            item = MediaItem(id: UUID(), title: suggestedTitle ?? link.deletingPathExtension().lastPathComponent,
                             kind: .stream, youtubeID: nil, source: link.absoluteString, position: 0)
        }
        next.insert(item, at: 0)
        return item
    }

    @discardableResult
    func importFile(_ url: URL) throws -> MediaItem {
        guard canSave else { throw MediaInputError.libraryUnavailable }
        let item = try Self.copyFile(url, into: files)
        return try finishImport(item)
    }

    @discardableResult
    func importFileInBackground(_ url: URL) async throws -> MediaItem {
        guard canSave else { throw MediaInputError.libraryUnavailable }
        let destination = files
        let item = try await Task.detached(priority: .userInitiated) {
            try Self.copyFile(url, into: destination)
        }.value
        return try finishImport(item)
    }

    private nonisolated static func copyFile(_ source: URL, into directory: URL) throws -> MediaItem {
        let ext = source.pathExtension.lowercased()
        guard source.isFileURL, ["mp4", "m4v", "mov"].contains(ext) else { throw MediaInputError.invalidFile }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        let name = id.uuidString + "." + ext
        let local = directory.appendingPathComponent(name)
        let didAccess = source.startAccessingSecurityScopedResource()
        defer { if didAccess { source.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do {
                let properties = try readable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard properties.isRegularFile == true, properties.isSymbolicLink != true else {
                    throw MediaInputError.invalidFile
                }
                try manager.copyItem(at: readable, to: local)
            } catch { copyError = error }
        }
        if let failure = copyError ?? coordinationError {
            try? manager.removeItem(at: local)
            throw failure
        }
        return MediaItem(id: id, title: source.deletingPathExtension().lastPathComponent, kind: .file,
                         youtubeID: nil, source: name, position: 0)
    }

    private func finishImport(_ item: MediaItem) throws -> MediaItem {
        do {
            try save([item] + items)
            return item
        } catch {
            if let local = localURL(for: item) { try? FileManager.default.removeItem(at: local) }
            throw error
        }
    }

    func url(for item: MediaItem) -> URL? {
        if item.id == Self.demoID {
            return Bundle.main.url(forResource: "playback-demo", withExtension: "mp4")
        }
        if item.kind == .file {
            guard let local = localURL(for: item), FileManager.default.fileExists(atPath: local.path) else { return nil }
            return local
        }
        return (try? MediaInput.parse(item.source))?.url
    }

    func demoItem() throws -> MediaItem {
        let item = MediaItem(id: Self.demoID, title: "Görüntü ve ses testi", kind: .file,
                             youtubeID: nil, source: "playback-demo.mp4", position: 0)
        guard url(for: item) != nil else { throw MediaInputError.missingDemo }
        return item
    }

    func rename(_ item: MediaItem, to title: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 120 else { throw MediaInputError.invalidTitle }
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        var updated = items
        updated[i].title = title
        try save(updated)
    }

    private func localURL(for item: MediaItem) -> URL? {
        guard item.kind == .file, ["mp4", "mov", "m4v"].contains(where: {
            item.source == item.id.uuidString + "." + $0
        }) else { return nil }
        return files.appendingPathComponent(item.source)
    }

    func remove(_ item: MediaItem) {
        guard let existing = items.first(where: { $0.id == item.id }) else { return }
        do {
            try save(items.filter { $0.id != item.id })
            if let local = localURL(for: existing), FileManager.default.fileExists(atPath: local.path) {
                try FileManager.default.removeItem(at: local)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func markPlayed(_ item: MediaItem) {
        guard let existing = items.first(where: { $0.id == item.id }) else { return }
        do { try moveToFront(existing) } catch { errorMessage = error.localizedDescription }
    }

    func updateProgress(_ seconds: Double, for item: MediaItem) {
        guard seconds.isFinite, seconds >= 0, let i = items.firstIndex(where: { $0.id == item.id }),
              items[i].position != seconds else { return }
        var updated = items
        updated[i].position = seconds
        do { try save(updated) } catch { errorMessage = error.localizedDescription }
    }

    private func moveToFront(_ item: MediaItem) throws {
        guard items.first?.id != item.id else { return }
        try save([item] + items.filter { $0.id != item.id })
    }

    private func save(_ updated: [MediaItem], shares: Set<UUID>? = nil) throws {
        guard canSave else { throw MediaInputError.libraryUnavailable }
        let receipts = shares ?? processedShares
        guard updated != items || receipts != processedShares else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Snapshot(items: updated, processedShares: receipts)).write(to: index, options: .atomic)
        items = updated
        processedShares = receipts
    }

    func drainInbox() {
        #if os(iOS)
        guard canSave else { return }
        do {
            if let records = try ShareInbox.pending() { try consume(records, acknowledge: ShareInbox.acknowledge) }
        } catch { errorMessage = error.localizedDescription }
        #endif
    }

    func consume(_ records: [ShareInboxRecord], acknowledge: (ShareInboxRecord) throws -> Void) throws {
        let pending = ShareInbox.ordered(records)
        var next = items
        let receipts = Set(pending.map { $0.1.id })
        for (_, entry) in pending where !processedShares.contains(entry.id) {
            try insertLink(entry.link.absoluteString, suggestedTitle: MediaInput.suggestedTitle(from: entry.title), into: &next)
        }
        // The media and its receipt reach disk together. A retry after a failed delete must not resurrect a removed video.
        try save(next, shares: receipts)
        for (record, _) in pending { try acknowledge(record) }
    }
}
