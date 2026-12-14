import Foundation

/// The phone owns its browsing position. Recording playback or editing a star
/// should not tear down thousands of rows when the player closes.
struct IPTVPhoneCatalog: Sendable {
    enum Scope: String, CaseIterable, Sendable {
        case all, live, movies, favorites

        var kind: IPTVBrowser.Kind {
            switch self {
            case .live: return .live
            case .movies: return .movies
            case .all, .favorites: return .all
            }
        }
    }

    struct Filter: Equatable, Sendable {
        let revision: UUID
        let query: String
        let group: String?
        let playlistID: UUID?
        let scope: Scope
        let favorites: Set<String>?
        let history: [String]

        func browse(_ source: [IPTVChannel]) throws -> IPTVBrowser {
            try IPTVBrowser.browse(source, kind: scope.kind, group: group, query: query,
                                   favorites: favorites, history: history)
        }
    }

    private static let pageSize = 100
    private var limit = IPTVPhoneCatalog.pageSize
    private(set) var displayed: Filter?
    private(set) var result = IPTVBrowser(recent: [], groups: [], channels: [])
    var visible: ArraySlice<IPTVChannel> { result.channels.prefix(limit) }

    init() {}

    func matchesPosition(_ request: Filter) -> Bool {
        guard let previous = displayed else { return false }
        return previous.revision == request.revision && previous.query == request.query &&
            previous.group == request.group && previous.playlistID == request.playlistID &&
            previous.scope == request.scope
    }

    mutating func apply(_ result: IPTVBrowser, for request: Filter) {
        if !matchesPosition(request) { limit = Self.pageSize }
        displayed = request
        self.result = result
    }

    // A late appearance callback from a discarded page must not advance a new search.
    func canAdvance(after id: String) -> Bool {
        limit < result.channels.count && visible.last?.id == id
    }

    mutating func advance() { limit += Self.pageSize }
}
