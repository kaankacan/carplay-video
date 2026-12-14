import CarVideoCore
import Foundation
import XCTest

final class PlaylistTests: XCTestCase {
    func testCatalogResolvesReferencesAndKeepsFirstEntryForDuplicateURLs() throws {
        let source = try MediaLink.playlistURL("https://media.example/lists/all.m3u")
        let text = """
        #EXTM3U
        #EXTINF:-1 group-title="News, Live" tvg-logo="../logos/one.png",Channel One
        ../one.m3u8
        #EXTINF:-1,Duplicate
        https://media.example/one.m3u8
        #EXTINF:-1 tvg-logo="file:///logo.png",Film
        ../movie/two.mp4
        """
        let document = try IPTVPlaylistParser.parse(text, source: source)
        guard case .channels(let channels) = document else { return XCTFail("Expected a catalog") }
        XCTAssertEqual(channels.map(\.name), ["Channel One", "Film"])
        let first = try XCTUnwrap(channels.first)
        XCTAssertEqual(first.group, "News, Live")
        XCTAssertEqual(first.url.absoluteString, "https://media.example/one.m3u8")
        XCTAssertEqual(first.logoURL?.absoluteString, "https://media.example/logos/one.png")
        XCTAssertFalse(first.isOnDemand)
        let last = try XCTUnwrap(channels.last)
        XCTAssertNil(last.logoURL)
        XCTAssertTrue(last.isOnDemand)
        XCTAssertNotEqual(first.id, last.id)
        XCTAssertEqual(try IPTVPlaylistParser.parse(Data(text.utf8), source: source), document)
    }

    func testHLSUsesOriginalPresentationInsteadOfListingSegments() throws {
        let source = try MediaLink.playlistURL("https://media.example/playlist.m3u8")
        let hls = "#EXTM3U\n#EXTINF:5,\npart.ts\n#EXT-X-ENDLIST"
        XCTAssertEqual(try IPTVPlaylistParser.parse(hls, source: source), .hls(source))
        XCTAssertThrowsError(try IPTVPlaylistParser.parse(hls)) { error in
            XCTAssertEqual(error as? MediaLinkError, .invalidPlaylist)
        }
    }

    func testLargeFileRetainsSplitUTF8AndFinalUnterminatedLine() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let block = String(repeating: "#" + String(repeating: "-", count: 1022) + "\n", count: 64)
        let chunk = Data(block.utf8)
        XCTAssertEqual(chunk.count, 65_536)
        var prefix = "#EXTM3U\n" + String(block.dropLast(1024)) + "#"
        let metadata = "\n#EXTINF:-1,T"
        prefix += String(repeating: "-", count: chunk.count - 1 - prefix.utf8.count - metadata.utf8.count)
        prefix += metadata
        XCTAssertEqual(prefix.utf8.count, chunk.count - 1)
        try Data((prefix + "ürkiye\r\nhttps://media.example/live\n").utf8).write(to: file)
        let writer = try FileHandle(forWritingTo: file)
        do {
            defer { try? writer.close() }
            _ = try writer.seekToEnd()
            for _ in 0..<256 { try writer.write(contentsOf: chunk) }
            try writer.write(contentsOf: Data("#EXTINF:-1,End\nhttps://media.example/last".utf8))
        }
        let result = try IPTVPlaylistParser.parse(file: file)
        guard case .channels(let channels) = result else { return XCTFail("Expected a catalog") }
        XCTAssertEqual(channels.map(\.name), ["Türkiye", "End"])
    }

    func testInvalidMediaIsRejected() {
        XCTAssertThrowsError(try IPTVPlaylistParser.parse("<html>Sign in</html>")) { error in
            XCTAssertEqual(error as? MediaLinkError, .invalidPlaylist)
        }
        XCTAssertThrowsError(try IPTVPlaylistParser.parse("#EXTM3U\nfile:///local.mov")) { error in
            XCTAssertEqual(error as? MediaLinkError, .noChannels)
        }
    }
}
