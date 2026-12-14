import Foundation
import Combine

struct BrowserBookmark: Identifiable, Codable {
    let id: UUID
    let title: String
    let url: URL
}

@MainActor
final class BrowserFavorites: ObservableObject {
    static let shared = BrowserFavorites()

    @Published private(set) var entries: [BrowserBookmark]
    private let defaults: UserDefaults
    private static let storageKey = "browser.favorites.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let bookmarks = try? JSONDecoder().decode([BrowserBookmark].self, from: data) {
            entries = bookmarks.filter { BrowserAddress.isWebURL($0.url) }
        } else {
            entries = []
        }
    }

    func contains(_ url: URL) -> Bool {
        entries.contains { Self.samePage($0.url, url) }
    }

    func toggle(title: String, url: URL) {
        guard BrowserAddress.isWebURL(url) else { return }
        if contains(url) {
            entries.removeAll { Self.samePage($0.url, url) }
        } else {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(BrowserBookmark(id: UUID(), title: trimmed.isEmpty ? (url.host ?? url.absoluteString) : trimmed, url: url))
        }
        save()
    }

    func remove(_ bookmark: BrowserBookmark) {
        entries.removeAll { $0.id == bookmark.id || Self.samePage($0.url, bookmark.url) }
        save()
    }

    private static func samePage(_ first: URL, _ second: URL) -> Bool {
        rootURL(first) == rootURL(second)
    }

    private static func rootURL(_ url: URL) -> URL {
        // WebKit adds a slash to a bare host. Keep that spelling change from
        // creating a second favorite, without folding paths, queries or fragments.
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.percentEncodedPath.isEmpty else { return url }
        components.percentEncodedPath = "/"
        return components.url ?? url
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
