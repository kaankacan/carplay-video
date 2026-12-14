import Foundation

@main
struct IPTVModelTests {
    static func main() throws {
        let source = URL(string: "https://provider.example/lists/channels.m3u?token=private")!
        let text = """
        \u{FEFF}#EXTM3U
        #EXTINF:-1 tvg-name="Ignored" group-title="Spor, Canlı",Türkiye, HD
        ../live/one.m3u8?token=a%2Bb
        #EXTINF:-1 group-title='Haber',İkinci Kanal
        rtsp://camera.example/live
        #EXTINF:-1,Duplicate
        rtsp://camera.example/live
        #EXTINF:-1,Unsafe
        javascript:alert(1)
        #EXTINF:-1,Türkçe
        #EXTGRP:Müzik
        https://cdn.example/live/channel
        """
        guard case .channels(let channels) = try IPTVPlaylistParser.parse(text, source: source) else { fatalError("Not a channel list") }
        precondition(channels.count == 3)
        precondition(channels[0].name == "Türkiye, HD" && channels[0].group == "Spor, Canlı")
        precondition(channels[0].url.absoluteString == "https://provider.example/live/one.m3u8?token=a%2Bb")
        precondition(channels[1].name == "İkinci Kanal" && channels[1].group == "Haber")
        precondition(channels[2].group == "Müzik")
        let renamed = IPTVChannel(name: "New name", group: "Other", url: channels[0].url)
        precondition(renamed.id == channels[0].id && !renamed.id.contains("token"))
        let roundTrip = try JSONDecoder().decode([IPTVChannel].self, from: JSONEncoder().encode(channels))
        precondition(roundTrip == channels)

        let logos = """
        #EXTM3U
        #EXTINF:-1 tvg-logo="../img/news.png",News
        https://tv.example/news
        #EXTINF:-1 tvg-logo="file:///private/logo.png",Bad path
        https://tv.example/bad
        #EXTINF:-1 tvg-logo="https://a:b@tv.example/img",Credentials
        https://tv.example/other
        """
        guard case .channels(let marked) = try IPTVPlaylistParser.parse(logos, source: source) else { fatalError() }
        precondition(marked.first?.logoURL?.absoluteString == "https://provider.example/img/news.png")
        precondition(marked.dropFirst().allSatisfy { $0.logoURL == nil })
        let legacy = Data(#"{"id":"old","name":"Legacy","url":"https://tv.example/legacy","group":"TV"}"#.utf8)
        let oldChannel = try JSONDecoder().decode(IPTVChannel.self, from: legacy)
        precondition(oldChannel.logoURL == nil)
        for hls in ["#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nsegment.ts",
                    "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1280000\nlow/index.m3u8"] {
            let document = try IPTVPlaylistParser.parse(hls, source: source)
            precondition(document == .hls(source))
        }
        for invalid in ["<html>Login required</html>", "#EXTM3Uevil\nhttps://example.com/a", "#EXTM3U\nfile:///private/a.mp4"] {
            do { _ = try IPTVPlaylistParser.parse(invalid, source: source); fatalError("Invalid list accepted") }
            catch is MediaLinkError {}
        }
        try testChunkBoundaries(source: source)
        try testLargeFile()

        let large = "#EXTM3U\n" + (1...6_000).map { "#EXTINF:-1 group-title=\"Test\",Kanal \($0)\nhttps://cdn.example/\($0).m3u8" }.joined(separator: "\n")
        guard case .channels(let imported) = try IPTVPlaylistParser.parse(large, source: source) else {
            fatalError("Large M3U list not recognized")
        }
        precondition(imported.count == 6_000 && imported.last?.name == "Kanal 6000")
        let savedLargeList = try JSONDecoder().decode([IPTVChannel].self, from: JSONEncoder().encode(imported))
        precondition(savedLargeList == imported)

        let longLine = "#EXTM3U\n#" + String(repeating: "a", count: 16_385)
        do { _ = try IPTVPlaylistParser.parse(longLine, source: source); fatalError("Oversized line accepted") }
        catch { precondition(error as? MediaLinkError == .invalidPlaylist) }

        for scheme in ["https", "http", "rtmp", "rtsp"] {
            let url = try MediaLink.parse(" \(scheme)://stream.example/live?secret=hidden \n")
            precondition(url.scheme == scheme && MediaLink.displayName(for: url) == "stream.example")
        }
        for invalid in ["javascript:alert(1)", "file:///private/movie.mp4", "https:///", "https://a.example:99999/", "https://a.example/\npassword"] {
            do { _ = try MediaLink.parse(invalid); fatalError("Invalid media URL accepted") }
            catch is MediaLinkError {}
        }
        do { _ = try MediaLink.parse("https://www.youtube.com/watch?v=example"); fatalError("Web page routed to media engine") }
        catch { precondition(error as? MediaLinkError == .webPage) }
        for invalid in ["rtsp://camera.example/live", "https://user:password@example.com/list.m3u"] {
            do { _ = try MediaLink.playlistURL(invalid); fatalError("Invalid playlist fetch accepted") }
            catch is MediaLinkError {}
        }
        for ext in ["mp4", "mov", "m4v", "m3u8"] {
            precondition(MediaLink.engine(for: URL(string: "https://cdn.example/movie.\(ext)?token=private")!) == .native)
        }
        for value in ["rtsp://camera.example/live", "rtmp://server.example/live", "https://cdn.example/movie.MKV"] {
            let url = try MediaLink.parse(value)
            precondition(MediaLink.engine(for: url) == .vlc)
        }
        print("IPTV models passed: metadata, relative URLs, redaction, duplicates, HLS, chunk boundaries, large files, line validation, engine routing and persistence.")
    }

    private static func testChunkBoundaries(source: URL) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m3u")
        defer { try? FileManager.default.removeItem(at: file) }
        let chunkSize = 64 * 1024
        let comments = String(repeating: "#" + String(repeating: "-", count: 1021) + "\r\n", count: 63)
        var text = "#EXTM3U\r\n" + comments + "#"
        let metadata = "\r\n#EXTINF:-1 group-title=\"Spor\",T"
        text += String(repeating: "-", count: chunkSize - 1 - text.utf8.count - metadata.utf8.count)
        text += metadata
        // Split the two bytes of ü across reads, then split a CRLF at the next boundary.
        precondition(text.utf8.count == chunkSize - 1)
        text += "ürkiye\r\n../first.m3u8\r\n" + comments + "#"
        text += String(repeating: "-", count: 2 * chunkSize - 1 - text.utf8.count)
        text += "\r"
        precondition(text.utf8.count == 2 * chunkSize)
        text += "\n#EXTINF:-1,Son\r\n../last.m3u8"
        try Data(text.utf8).write(to: file)
        guard case .channels(let parsed) = try IPTVPlaylistParser.parse(file: file, source: source) else {
            fatalError("Failed to read a split UTF-8 character or CRLF")
        }
        precondition(parsed.count == 2)
        precondition(parsed[0].name == "Türkiye" && parsed[0].group == "Spor")
        precondition(parsed[1].name == "Son" && parsed[1].url.absoluteString == "https://provider.example/last.m3u8")

        try Data((text + "\r\n#EXT-X-ENDLIST").utf8).write(to: file)
        let hls = try IPTVPlaylistParser.parse(file: file, source: source)
        precondition(hls == .hls(source), "A late HLS tag must override earlier segment URLs")

        var latin = Data("#EXTM3U\r\n#EXTINF:-1,Caf".utf8)
        latin.append(0xE9)
        latin.append(contentsOf: "\r\nhttps://cdn.example/live".utf8)
        guard case .channels(let legacy) = try IPTVPlaylistParser.parse(latin, source: nil) else {
            fatalError("Latin-1 playlist not recognized")
        }
        precondition(legacy.count == 1 && legacy[0].name == "Café")
    }

    private static func testLargeFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m3u")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("#EXTM3U\n".utf8).write(to: file)
        let count = 100_001
        // Keep only a small write buffer. Do not construct a second copy of the entire playlist.
        do {
            let writer = try FileHandle(forWritingTo: file)
            defer { try? writer.close() }
            _ = try writer.seekToEnd()
            let comment = "#" + String(repeating: "x", count: 145) + "\n"
            var batch = Data()
            for index in 1...count {
                batch.append(contentsOf: comment.utf8)
                batch.append(contentsOf: "https://cdn.example/\(index).m3u8".utf8)
                if index < count { batch.append(0x0A) }
                if batch.count >= 64 * 1024 || index == count {
                    try writer.write(contentsOf: batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }
            let bytes = try writer.offset()
            precondition(bytes > 16 * 1024 * 1024)
        }
        guard case .channels(let channels) = try IPTVPlaylistParser.parse(file: file, source: nil) else {
            fatalError("Large local playlist not recognized")
        }
        precondition(channels.count == count)
        precondition(channels.first?.url.absoluteString == "https://cdn.example/1.m3u8")
        precondition(channels[50_000].url.absoluteString == "https://cdn.example/50001.m3u8")
        precondition(channels.last?.url.absoluteString == "https://cdn.example/100001.m3u8")
    }
}
