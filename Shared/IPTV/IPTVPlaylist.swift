import Foundation
import CryptoKit

/// A parsed channel. The URL may contain private provider parameters. Use the
/// channel ID for identity and the channel name for display.
public struct IPTVChannel: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let group: String
    public let url: URL
    public let logoURL: URL?

    // M3U has no mandatory live/VOD flag. Keep unclassified streams under Live.
    public var isOnDemand: Bool {
        if ["mp4", "mkv", "mov", "m4v", "avi", "webm"].contains(url.pathExtension.lowercased()) { return true }
        let path = url.path.lowercased()
        if path.hasPrefix("/movie/") || path.hasPrefix("/series/") { return true }
        return ["vod", "movies", "films", "filmler", "diziler"].contains(group.lowercased())
    }

    static func validatedLogo(_ url: URL?) -> URL? {
        guard let url, url.absoluteString.utf8.count <= 2048,
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), host.contains("."), !host.hasSuffix(".local"),
              !host.hasSuffix(".localhost"), !host.contains(":"), host.last?.isLetter == true,
              !host.hasSuffix(".internal") else { return nil }
        return url
    }

    private static let hexBytes = (0...255).map { String(format: "%02x", $0) }

    init(name: String, group: String = "", url: URL, logoURL: URL? = nil) {
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        self.group = String(group.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        self.url = url
        self.logoURL = Self.validatedLogo(logoURL)
        // Stable across refreshes without exposing stream credentials as identifiers.
        id = SHA256.hash(data: Data(url.absoluteString.utf8)).map { Self.hexBytes[Int($0)] }.joined()
    }
}

struct IPTVPlaylist: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    let source: URL?
    var channels: [IPTVChannel]
    var updated: Date
}

/// A channel catalog or a single HLS presentation. The HLS case retains
/// the original URL so the player can load its variants or segments.
public enum IPTVDocument: Equatable, Sendable {
    case channels([IPTVChannel])
    case hls(URL)
}

/// Parses extended M3U playlists locally. The optional source URL resolves
/// relative references and identifies the presentation for HLS playlists.
public enum IPTVPlaylistParser {
    private static let groupTitle = attributePattern("group-title")
    private static let logo = attributePattern("tvg-logo")
    private static let channelName = attributePattern("tvg-name")

    /// One pass for security-scoped files and completed URLSession downloads.
    /// Keep only the unfinished line between reads, including split UTF-8 scalars.
    public static func parse(file url: URL, source: URL? = nil,
                             validatePrefix: (Data) throws -> Void = { _ in }) throws -> IPTVDocument {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var parser = Reader(source: source)
        var first = true
        while let chunk = try handle.read(upToCount: 64 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            if first {
                try validatePrefix(chunk)
                first = false
            }
            try autoreleasepool { try parser.append(chunk) }
        }
        return try parser.finish()
    }

    /// Parse UTF-8 or Latin-1 bytes already held by the caller.
    public static func parse(_ data: Data, source: URL? = nil) throws -> IPTVDocument {
        var parser = Reader(source: source)
        var start = data.startIndex
        while start < data.endIndex {
            try Task.checkCancellation()
            let end = start + min(data.endIndex - start, 64 * 1024)
            try autoreleasepool { try parser.append(data[start..<end]) }
            start = end
        }
        return try parser.finish()
    }

    /// Parse playlist text. Provide a source URL for relative links or HLS.
    public static func parse(_ text: String, source: URL? = nil) throws -> IPTVDocument {
        try parse(Data(text.utf8), source: source)
    }

    private struct Reader {
        let source: URL?
        private var lineBytes: [UInt8] = []
        private var headerSeen = false
        private var isHLS = false
        private var channels: [IPTVChannel] = []
        private var seen = Set<URL>()
        private var pendingName: String?
        private var pendingGroup = ""
        private var pendingLogo: URL?

        init(source: URL?) { self.source = source }

        mutating func append(_ data: Data) throws {
            try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var start = 0
                for index in bytes.indices where bytes[index] == 10 || bytes[index] == 13 {
                    try appendLineBytes(bytes[start..<index])
                    try consumeLine()
                    start = index + 1
                }
                try appendLineBytes(bytes[start...])
            }
        }

        private mutating func appendLineBytes<Bytes: Collection>(_ part: Bytes) throws where Bytes.Element == UInt8 {
            // Reject a single unbroken, malformed record, regardless of the file size.
            guard part.count <= 16_384 - lineBytes.count else { throw MediaLinkError.invalidPlaylist }
            lineBytes.append(contentsOf: part)
        }

        private mutating func consumeLine() throws {
            guard !lineBytes.isEmpty else { return }
            defer { lineBytes.removeAll(keepingCapacity: true) }
            guard !isHLS else { return }
            guard let raw = String(bytes: lineBytes, encoding: .utf8)
                    ?? String(bytes: lineBytes, encoding: .isoLatin1) else { throw MediaLinkError.invalidPlaylist }
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }
            if !headerSeen {
                let header = line.replacingOccurrences(of: "\u{FEFF}", with: "").uppercased()
                guard header == "#EXTM3U" || header.hasPrefix("#EXTM3U ") || header.hasPrefix("#EXTM3U\t") else {
                    throw MediaLinkError.invalidPlaylist
                }
                headerSeen = true
                return
            }
            let tag = line.prefix(8).uppercased()
            if tag.hasPrefix("#EXT-X-") {
                // An HLS tag can follow URLs. Those URLs are segments, not channels.
                isHLS = true
                channels.removeAll()
                seen.removeAll()
                return
            }
            if tag == "#EXTINF:" {
                pendingLogo = IPTVPlaylistParser.attribute(IPTVPlaylistParser.logo, in: line).flatMap { value -> URL? in
                    guard !value.isEmpty, value.utf8.count <= 2048 else { return nil }
                    return URL(string: value, relativeTo: source)?.absoluteURL
                }
                pendingName = IPTVPlaylistParser.title(in: line)
                pendingGroup = IPTVPlaylistParser.attribute(IPTVPlaylistParser.groupTitle, in: line) ?? ""
                if pendingName?.isEmpty != false { pendingName = IPTVPlaylistParser.attribute(IPTVPlaylistParser.channelName, in: line) }
                return
            }
            if tag == "#EXTGRP:" {
                pendingGroup = String(line.dropFirst(8))
                return
            }
            if line.hasPrefix("#") || line.hasPrefix("\u{FEFF}") { return }
            defer { pendingLogo = nil; pendingName = nil; pendingGroup = "" }
            guard let resolved = URL(string: line, relativeTo: source)?.absoluteURL,
                  let url = try? MediaLink.parse(resolved.absoluteString), seen.insert(url).inserted else { return }
            let name = pendingName.flatMap { $0.isEmpty ? nil : $0 }
                ?? NSLocalizedString("Kanal", comment: "") + " \(channels.count + 1)"
            channels.append(IPTVChannel(name: name, group: pendingGroup, url: url, logoURL: pendingLogo))
        }

        mutating func finish() throws -> IPTVDocument {
            try Task.checkCancellation()
            try consumeLine()
            guard headerSeen else { throw MediaLinkError.invalidPlaylist }
            if isHLS {
                guard let source else { throw MediaLinkError.invalidPlaylist }
                return .hls(source)
            }
            guard !channels.isEmpty else { throw MediaLinkError.noChannels }
            return .channels(channels)
        }
    }

    private static func title(in line: String) -> String? {
        var quote: Character?
        for index in line.indices {
            let char = line[index]
            if char == "\"" || char == "'" {
                if quote == char { quote = nil } else if quote == nil { quote = char }
            } else if char == ",", quote == nil {
                return String(line[line.index(after: index)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func attributePattern(_ key: String) -> NSRegularExpression {
        let pattern = "(?:^|\\s)" + NSRegularExpression.escapedPattern(for: key) + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s,]+))"
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func attribute(_ regex: NSRegularExpression, in line: String) -> String? {
        guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        for index in 1..<match.numberOfRanges {
            if let range = Range(match.range(at: index), in: line) { return String(line[range]) }
        }
        return nil
    }
}
