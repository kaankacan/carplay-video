import UIKit
import XCTest
@testable import CarPlayVideo

final class IPTVImportTests: XCTestCase {
    private static let libraryFile = IPTVCatalogArchive.fileName

    // The body crosses the old 16 MiB boundary without relying on an oversized
    // line. Keep valid entries on both sides so truncation cannot pass the test.
    private static func writeLargeList(extraChannels: Int, to write: (Data) throws -> Void) rethrows {
        try write(Data("\u{FEFF}#EXTM3U\r\n#EXTINF:-1,Haber\r\nhttps://tv.example/news\r\n".utf8))
        let comment = "# " + String(repeating: "a", count: 8_188) + "\r\n"
        let block = Data(String(repeating: comment, count: 8).utf8)
        for _ in 0..<256 { try write(block) }
        for index in 0..<extraChannels {
            try write(Data("#EXTINF:-1,Kanal \(index)\r\nhttps://tv.example/live/\(index)\r\n".utf8))
        }
        try write(Data("#EXTINF:-1 group-title=\"Spor\",Son yayın\r\nhttps://tv.example/sport".utf8))
    }

    private actor Provider {
        enum Reply: Sendable {
            case bytes(String), largeList, timeout, rateLimited
        }
        private var replies: [Reply]
        private(set) var requests: [URL] = []

        init(_ replies: [Reply]) { self.replies = replies }

        func fetch(_ url: URL) throws -> (Data, URL) {
            requests.append(url)
            guard !replies.isEmpty else { throw URLError(.badServerResponse) }
            switch replies.removeFirst() {
            case .bytes(let text): return (Data(text.utf8), url)
            case .largeList:
                var data = Data()
                IPTVImportTests.writeLargeList(extraChannels: 1_000) { data.append($0) }
                return (data, url)
            case .timeout:
                throw URLError(.timedOut, userInfo: [
                    NSURLErrorFailingURLErrorKey: url, NSLocalizedDescriptionKey: url.absoluteString
                ])
            case .rateLimited: throw IPTVImportFailure.rateLimited
            }
        }
    }

    @MainActor
    private func waitForImport(_ store: IPTVStore, timeout: Duration = .seconds(5)) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while store.isLoading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(store.isLoading)
    }

    func testImportFailuresAreActionableAndRedactProviderSecrets() throws {
        let statuses: [(Int, IPTVImportFailure, Bool)] = [
            (401, .denied, false), (403, .denied, false), (404, .missing, false), (410, .missing, false),
            (408, .timeout, true), (429, .rateLimited, true), (500, .server, true), (503, .server, true),
            (200, .webPage, false)
        ]
        for (status, expected, retryable) in statuses {
            XCTAssertThrowsError(try IPTVImportFailure.validate(status: status, mimeType: "text/html")) {
                XCTAssertEqual($0 as? IPTVImportFailure, expected)
            }
            XCTAssertEqual(expected.canRetry, retryable)
        }
        XCTAssertNoThrow(try IPTVImportFailure.validate(status: 200, mimeType: "text/plain"))
        XCTAssertThrowsError(try IPTVImportFailure.rejectWebPage(Data("\u{FEFF} \n<!DOCTYPE HTML><form>".utf8))) {
            XCTAssertEqual($0 as? IPTVImportFailure, .webPage)
        }
        XCTAssertNoThrow(try IPTVImportFailure.rejectWebPage(Data("#EXTM3U\n#EXTINF:-1,Test".utf8)))
        let failures: [(URLError.Code, IPTVImportFailure)] = [
            (.networkConnectionLost, .offline), (.notConnectedToInternet, .offline), (.timedOut, .timeout),
            (.cannotConnectToHost, .server), (.serverCertificateUntrusted, .insecure)
        ]
        for (code, expected) in failures {
            let error = URLError(code, userInfo: [NSLocalizedDescriptionKey: "https://provider.example/?token=SECRET"])
            let result = try XCTUnwrap(IPTVImportFailure.classify(error))
            XCTAssertEqual(result, expected)
            XCTAssertFalse(result.localizedDescription.contains("SECRET"))
        }
        XCTAssertFalse(IPTVImportFailure.insecure.canRetry)
        XCTAssertNil(IPTVImportFailure.classify(URLError(.cancelled)))
    }

    @MainActor
    func testRetryRestoresFailedRefreshWithoutDroppingChannels() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = "#EXTM3U\n#EXTINF:-1,News\nhttps://example.org/live.m3u8\n"
        let update = original + "#EXTINF:-1,Sport\nhttps://example.org/sport.m3u8\n"
        let provider = Provider([.bytes(original), .timeout, .bytes(update), .bytes("<html><form>Sign in</form>")])
        let store = IPTVStore(directory: folder, fetch: { try await provider.fetch($0) })
        let url = try XCTUnwrap(URL(string: "https://provider.example/get?token=SECRET"))
        store.add(url.absoluteString, name: "News")
        try await waitForImport(store)
        let old = try XCTUnwrap(store.playlists.first)
        let channel = try XCTUnwrap(old.channels.first)
        store.toggleFavorite(channel)
        store.didPlay(channel.id)
        let file = folder.appendingPathComponent(Self.libraryFile)
        let saved = try Data(contentsOf: file)
        let revision = store.catalogRevision
        store.refresh(old)
        try await waitForImport(store)
        XCTAssertEqual(store.errorMessage, IPTVImportFailure.timeout.localizedDescription)
        let retry = try XCTUnwrap(store.retryID)
        XCTAssertEqual(store.catalogRevision, revision)
        XCTAssertEqual(store.playlists, [old])
        XCTAssertEqual(try Data(contentsOf: file), saved)
        store.retryImport(retry)
        store.retryImport(retry) // A second tap must not submit a duplicate request.
        try await waitForImport(store)
        XCTAssertNil(store.retryID)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.playlists.map(\.id), [old.id])
        XCTAssertEqual(store.allChannels.map(\.name), ["News", "Sport"])
        XCTAssertTrue(store.favoriteIDs.contains(channel.id))
        XCTAssertEqual(store.recentIDs, [channel.id])
        let upgraded = try Data(contentsOf: file)
        store.refresh(old)
        try await waitForImport(store)
        XCTAssertEqual(store.errorMessage, IPTVImportFailure.webPage.localizedDescription)
        XCTAssertNil(store.retryID)
        XCTAssertEqual(try Data(contentsOf: file), upgraded)
        let requested = await provider.requests
        XCTAssertEqual(requested, [url, url, url, url])
    }

    @MainActor
    func testSupersedingImportRevokesRetryAndDoesNotPersistFailedLink() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = "https://provider.example/first?token=SECRET"
        let second = "https://provider.example/second?token=NEW"
        let provider = Provider([.timeout, .rateLimited, .timeout, .bytes("#EXTM3U\n#EXTINF:-1,News\nhttps://example.org/live\n")])
        let store = IPTVStore(directory: folder, fetch: { try await provider.fetch($0) })
        store.add(first)
        try await waitForImport(store)
        let old = try XCTUnwrap(store.retryID)
        XCTAssertFalse(try XCTUnwrap(store.errorMessage).contains("SECRET"))
        store.add(second)
        try await waitForImport(store)
        let current = try XCTUnwrap(store.retryID)
        store.retryImport(old)
        store.dismissRetry(old)
        XCTAssertFalse(store.isLoading)
        XCTAssertEqual(store.retryID, current)
        store.dismissRetry(current)
        store.retryImport(current)
        XCTAssertFalse(store.isLoading)
        XCTAssertNil(store.retryID)
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(Self.libraryFile).path))
        store.add(second, name: "My list")
        try await waitForImport(store)
        store.retryImport(try XCTUnwrap(store.retryID))
        try await waitForImport(store)
        XCTAssertEqual(store.playlists.map(\.name), ["My list"])
        XCTAssertNil(store.retryID)
        let requested = await provider.requests
        XCTAssertEqual(requested.map(\.absoluteString), [first, second, second, second])
        let saved = try Data(contentsOf: folder.appendingPathComponent(Self.libraryFile))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("SECRET"))
    }

    @MainActor
    func testLocalFileImportPersistsAndCanBeFilteredByPlaylist() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let news = directory.appendingPathComponent("Haber.m3u")
        let sports = directory.appendingPathComponent("Spor.m3u8")
        let stream = "https://iptv.example/live/channel.m3u8"
        try Data("#EXTM3U\n#EXTINF:-1 group-title=\"Haber\",Haber Kanalı\n\(stream)\n".utf8).write(to: news)
        try Data("#EXTM3U\n#EXTINF:-1 group-title=\"Spor\",Spor Kanalı\n\(stream)\n".utf8).write(to: sports)

        let store = IPTVStore(directory: directory)
        for file in [news, sports] {
            store.addFile(file)
            for _ in 0..<100 where store.isLoading {
                try await Task.sleep(for: .milliseconds(30))
            }
            XCTAssertFalse(store.isLoading)
            XCTAssertNil(store.errorMessage)
        }

        let channel = try XCTUnwrap(store.allChannels.first)
        let file = directory.appendingPathComponent(Self.libraryFile)
        let before = try Data(contentsOf: file)
        store.toggleFavorite(channel)
        store.didPlay(channel.id)
        store.didPlay(channel.id)
        XCTAssertEqual(try Data(contentsOf: file), before)
        let restored = IPTVStore(directory: directory)
        for _ in 0..<100 where restored.isLoading { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertFalse(restored.isLoading)
        XCTAssertEqual(restored.playlists.count, 2)
        XCTAssertTrue(restored.playlists.allSatisfy { $0.source == nil })
        XCTAssertEqual(restored.allChannels.count, 1)
        XCTAssertEqual(restored.recentIDs, [channel.id])
        XCTAssertTrue(restored.favoriteIDs.contains(channel.id))
        restored.clearHistory()
        XCTAssertTrue(restored.recentIDs.isEmpty)
        let newsID = try XCTUnwrap(restored.playlists.first { $0.name == "Haber" }?.id)
        XCTAssertEqual(restored.channels(query: "haber", group: "Haber", playlistID: newsID).map(\.name), ["Haber Kanalı"])
        XCTAssertTrue(restored.channels(query: "spor", playlistID: newsID).isEmpty)
    }

    @MainActor
    func testLargeLocalFileImportsPastSixteenMiBAndSurvivesRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("large.m3u")
        let bytes = try await Task.detached {
            try Data().write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try IPTVImportTests.writeLargeList(extraChannels: 0) { try handle.write(contentsOf: $0) }
            return try handle.offset()
        }.value
        XCTAssertGreaterThan(bytes, 16 * 1024 * 1024)

        let store = IPTVStore(directory: folder)
        store.addFile(file)
        try await waitForImport(store, timeout: .seconds(60))
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.allChannels.map(\.name), ["Haber", "Son yayın"])
        try FileManager.default.removeItem(at: file)
        let restored = IPTVStore(directory: folder)
        try await waitForImport(restored)
        XCTAssertNil(restored.errorMessage)
        XCTAssertEqual(restored.allChannels, store.allChannels)
        XCTAssertEqual(restored.groups(playlistID: nil), ["Spor"])
    }

    func testLargeDownloadedPlaylistAcceptsContentLengthAndResolvesRedirects() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("download.tmp")
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try Self.writeLargeList(extraChannels: 0) { try handle.write(contentsOf: $0) }
        try handle.write(contentsOf: Data("\n#EXTINF:-1,Test\nlast.m3u8".utf8))
        let size = try handle.offset()
        try handle.close()
        XCTAssertGreaterThan(size, 16 * 1024 * 1024)
        let url = try XCTUnwrap(URL(string: "https://cdn.example/new/location/list.m3u"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                    headerFields: ["Content-Length": String(size)]))
        let document = try IPTVPlaylistLoader.consumeDownload(file, response: response)
        guard case .channels(let entries) = document else { return XCTFail("Expected a playlist") }
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.last?.url.absoluteString, "https://cdn.example/new/location/last.m3u8")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        try Data("<!DOCTYPE html><body>Sign in</body>".utf8).write(to: file)
        XCTAssertThrowsError(try IPTVPlaylistLoader.consumeDownload(file, response: response)) {
            XCTAssertEqual($0 as? IPTVImportFailure, .webPage)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTruncatedCatalogIsNeverReturnedAsAPartialList() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let channel = IPTVChannel(name: "Test", url: try XCTUnwrap(URL(string: "https://example.org/live")))
        let list = IPTVPlaylist(id: UUID(), name: "My list", source: nil, channels: [channel], updated: Date())
        try IPTVCatalogArchive(playlists: [list], favorites: [channel.id]).save(in: folder)
        let file = folder.appendingPathComponent(Self.libraryFile)
        var bytes = try Data(contentsOf: file)
        bytes.removeLast()
        try bytes.write(to: file)
        XCTAssertThrowsError(try IPTVCatalogArchive.read(from: folder))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    @MainActor
    func testLargeRefreshThenFailurePreservesSavedChannelsAndSelections() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let provider = Provider([.bytes("#EXTM3U\nhttps://tv.example/news\n"), .largeList, .timeout])
        let store = IPTVStore(directory: folder, fetch: { try await provider.fetch($0) })
        store.add("https://tv.example/catalog.m3u", name: "TV")
        try await waitForImport(store)
        let first = try XCTUnwrap(store.playlists.first)
        let favorite = try XCTUnwrap(first.channels.first)
        store.toggleFavorite(favorite)
        store.didPlay(favorite.id)

        store.refresh(first)
        try await waitForImport(store, timeout: .seconds(60))
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.playlists.map(\.id), [first.id])
        XCTAssertEqual(store.allChannels.count, 1_002)
        XCTAssertEqual(store.allChannels.last?.name, "Son yayın")
        let snapshot = folder.appendingPathComponent(Self.libraryFile)
        let saved = try await Task.detached { try Data(contentsOf: snapshot) }.value
        let revision = store.catalogRevision
        store.refresh(try XCTUnwrap(store.playlists.first))
        try await waitForImport(store)
        XCTAssertEqual(store.errorMessage, IPTVImportFailure.timeout.localizedDescription)
        XCTAssertEqual(store.catalogRevision, revision)
        let unchanged = try await Task.detached { try Data(contentsOf: snapshot) == saved }.value
        XCTAssertTrue(unchanged)

        let restored = IPTVStore(directory: folder)
        try await waitForImport(restored)
        XCTAssertNil(restored.errorMessage)
        XCTAssertEqual(restored.playlists.map(\.id), [first.id])
        XCTAssertEqual(restored.allChannels.count, 1_002)
        XCTAssertEqual(restored.allChannels.first?.id, favorite.id)
        XCTAssertEqual(restored.allChannels.last?.name, "Son yayın")
        XCTAssertTrue(restored.favoriteIDs.contains(favorite.id))
        XCTAssertEqual(restored.recentIDs, [favorite.id])
    }

    @MainActor
    func testLegacySnapshotKeepsFavoriteUntilAndAfterFirstSuccessfulWrite() async throws {
        struct LegacySnapshot: Encodable {
            let playlists: [IPTVPlaylist]
            let favorites: Set<String>
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let legacy = folder.appendingPathComponent("library-v1.json")
        let current = folder.appendingPathComponent(Self.libraryFile)
        let channel = IPTVChannel(name: "Haber", url: try XCTUnwrap(URL(string: "https://tv.example/news")))
        let list = IPTVPlaylist(id: UUID(), name: "TV", source: URL(string: "https://tv.example/list.m3u"),
                                channels: [channel], updated: Date())
        let bytes = try JSONEncoder().encode(LegacySnapshot(playlists: [list], favorites: [channel.id]))
        try bytes.write(to: legacy)

        let store = IPTVStore(directory: folder, fetch: { _ in throw URLError(.timedOut) })
        try await waitForImport(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.playlists.map(\.id), [list.id])
        XCTAssertTrue(store.favoriteIDs.contains(channel.id))
        store.refresh(list)
        try await waitForImport(store)
        XCTAssertEqual(store.errorMessage, IPTVImportFailure.timeout.localizedDescription)
        XCTAssertEqual(try Data(contentsOf: legacy), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))

        store.rename(list, to: "Yeni ad")
        try await waitForImport(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        let restored = IPTVStore(directory: folder)
        try await waitForImport(restored)
        XCTAssertNil(restored.errorMessage)
        XCTAssertEqual(restored.playlists.map(\.id), [list.id])
        XCTAssertEqual(restored.playlists.first?.name, "Yeni ad")
        XCTAssertEqual(restored.channels(favoritesOnly: true), [channel])
    }

    @MainActor
    func testTwentyFirstPlaylistSurvivesRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = IPTVStore(directory: folder, fetch: { url in
            (Data("#EXTM3U\nhttps://tv.example/live/\(url.lastPathComponent)\n".utf8), url)
        })
        for index in 1...21 {
            store.add("https://tv.example/list/\(index)", name: "TV \(index)")
            try await waitForImport(store)
            XCTAssertNil(store.errorMessage)
        }
        XCTAssertEqual(store.playlists.count, 21)
        let restored = IPTVStore(directory: folder)
        try await waitForImport(restored)
        XCTAssertNil(restored.errorMessage)
        XCTAssertEqual(restored.playlists.map(\.id), store.playlists.map(\.id))
        XCTAssertEqual(restored.allChannels.count, 21)
    }

    func testGroupCountsHistoryAndFilters() throws {
        let live = IPTVChannel(name: "Live", group: "News", url: try XCTUnwrap(URL(string: "https://tv.example/live.m3u8")))
        let film = IPTVChannel(name: "Movie", group: "Cinema", url: try XCTUnwrap(URL(string: "https://tv.example/movie/1")))
        let items = [live, film]
        let all = try IPTVBrowser.browse(items, kind: .all, group: nil, query: "", favorites: nil, history: [film.id, "gone"])
        XCTAssertEqual(all.recent, [film])
        XCTAssertEqual(all.groups.map(\.count), [2, 1, 1])
        let movies = try IPTVBrowser.browse(items, kind: .movies, group: nil, query: "", favorites: nil, history: [])
        XCTAssertEqual(movies.channels, [film])
        let favorite = try IPTVBrowser.browse(items, kind: .live, group: "News", query: "news", favorites: [live.id], history: [])
        XCTAssertEqual(favorite.channels, [live])
        let filtered = try IPTVBrowser.browse(items, kind: .live, group: nil, query: "Movie", favorites: nil, history: [])
        XCTAssertTrue(filtered.channels.isEmpty)
    }

    @MainActor
    func testChannelGridUsesReusableTilesOnCompactScreen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("example.m3u")
        try Data("#EXTM3U\n#EXTINF:-1,Test\nhttps://example.org/live\n".utf8).write(to: file)
        let store = IPTVStore(directory: folder)
        store.addFile(file)
        for _ in 0..<100 where store.isLoading { try await Task.sleep(for: .milliseconds(30)) }
        var played: IPTVChannel?
        let controller = IPTVLibraryViewController(store: store, requestText: { _, _ in }, onPlay: { played = $0 })
        controller.view.frame = CGRect(x: 0, y: 0, width: 480, height: 240)
        controller.view.layoutIfNeeded()
        let stack = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIStackView }.first)
        let grid = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? UICollectionView }.first)
        for _ in 0..<100 where grid.numberOfSections == 0 { try await Task.sleep(for: .milliseconds(20)) }
        grid.layoutIfNeeded()
        XCTAssertEqual(grid.numberOfSections, 1)
        XCTAssertGreaterThan(grid.bounds.height, 100)
        controller.collectionView(grid, didSelectItemAt: IndexPath(item: 300, section: 0))
        XCTAssertNil(played)
        controller.collectionView(grid, didSelectItemAt: IndexPath(item: 0, section: 0))
        XCTAssertEqual(played?.name, "Test")
    }
}
