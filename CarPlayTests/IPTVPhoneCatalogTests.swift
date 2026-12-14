import XCTest
@testable import CarPlayVideo

final class IPTVPhoneCatalogTests: XCTestCase {
    func testLargeCatalogKeepsSearchGlobalAndPlaybackPositionStable() throws {
        let revision = UUID()
        let firstPlaylist = UUID()
        let secondPlaylist = UUID()
        let channels = try (0..<6_000).map { index -> IPTVChannel in
            let category = index % 2 == 0 ? "Haber" : "Sinema"
            let path = index % 2 == 0 ? "live" : "movie"
            let url = try XCTUnwrap(URL(string: "https://tv.example/\(path)/\(index)"))
            return IPTVChannel(name: "TV \(index)", group: category, url: url)
        }
        let first = channels[0]
        let last = channels[5_999]
        func request(_ scope: IPTVPhoneCatalog.Scope = .all, query: String = "", group: String? = nil,
                     history: [String] = [], playlistID: UUID? = nil) -> IPTVPhoneCatalog.Filter {
            .init(revision: revision, query: query, group: group, playlistID: playlistID ?? firstPlaylist,
                  scope: scope, favorites: scope == .favorites ? Set([first.id, last.id]) : nil, history: history)
        }

        var catalog = IPTVPhoneCatalog()
        let all = request()
        catalog.apply(try all.browse(channels), for: all)
        XCTAssertEqual(catalog.result.channels.count, 6_000)
        XCTAssertEqual(catalog.result.groups.map(\.count), [6_000, 3_000, 3_000])
        XCTAssertEqual(catalog.visible.count, 100)
        let boundary = try XCTUnwrap(catalog.visible.last)
        XCTAssertTrue(catalog.canAdvance(after: boundary.id))
        catalog.advance()
        XCTAssertFalse(catalog.canAdvance(after: boundary.id))
        XCTAssertEqual(catalog.visible.count, 200)

        let resumed = request(history: [last.id, first.id])
        catalog.apply(try resumed.browse(channels), for: resumed)
        XCTAssertEqual(catalog.result.recent, [last, first])
        XCTAssertEqual(catalog.visible.count, 200)

        let search = request(query: "TV 5999")
        XCTAssertFalse(catalog.matchesPosition(search))
        catalog.apply(try search.browse(channels), for: search)
        XCTAssertEqual(Array(catalog.visible), [last])
        XCTAssertFalse(catalog.canAdvance(after: last.id))

        let other = request(playlistID: secondPlaylist)
        catalog.apply(try other.browse(channels), for: other)
        XCTAssertEqual(catalog.visible.count, 100)
        XCTAssertFalse(catalog.matchesPosition(all))
        XCTAssertEqual(try request(.favorites).browse(channels).channels, [first, last])
        XCTAssertEqual(try request(.movies, group: "Sinema").browse(channels).channels.count, 3_000)
        XCTAssertTrue(try request(.live, group: "Sinema").browse(channels).channels.isEmpty)
        XCTAssertEqual(try request(.live, query: "Haber").browse(channels).channels.count, 3_000)
    }
}
