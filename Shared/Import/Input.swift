import Foundation
#if os(iOS) && !SWIFT_PACKAGE
import Security
#endif

enum MediaInputError: LocalizedError {
    case unsupportedLink
    case invalidFile
    case libraryUnavailable
    case invalidTitle
    case missingDemo

    var errorDescription: String? {
        switch self {
        case .unsupportedLink:
            return NSLocalizedString("Bir YouTube video bağlantısı ya da HTTPS üzerinden MP3, M4A, AAC, MP4 veya M3U8 adresi gir.", comment: "")
        case .invalidFile:
            return NSLocalizedString("Dosyalar’dan MP4, M4V veya MOV biçiminde bir video seç.", comment: "")
        case .libraryUnavailable:
            return NSLocalizedString("Arşiv okunamadı. Kayıtlarını korumak için değişiklikler durduruldu.", comment: "")
        case .invalidTitle:
            return NSLocalizedString("1 ile 120 karakter arasında bir başlık gir.", comment: "")
        case .missingDemo:
            return NSLocalizedString("Görüntü ve ses testi bu sürümde bulunamadı.", comment: "")
        }
    }
}

enum MediaInput: Equatable, Sendable {
    case youtube(String)
    case stream(URL)

    var url: URL {
        switch self {
        case .youtube(let id): return URL(string: "https://www.youtube.com/watch?v=\(id)")!
        case .stream(let url): return url
        }
    }

    static func parse(_ raw: String) throws -> MediaInput {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 65_536 else { throw MediaInputError.unsupportedLink }
        if !text.contains(where: { $0.isWhitespace }), let result = parseCandidate(text) {
            return result
        }

        let range = NSRange(text.startIndex..., in: text)
        let punctuation = CharacterSet(charactersIn: ".,;:!?)]}»”’")
        for match in urlPattern.matches(in: text, range: range) {
            guard let range = Range(match.range, in: text) else { continue }
            let token = String(text[range])
            let candidate = String(token.reversed().drop(while: { character in
                character.unicodeScalars.allSatisfy(punctuation.contains)
            }).reversed())
            if let result = parseCandidate(candidate) { return result }
        }
        throw MediaInputError.unsupportedLink
    }

    static func isAudioURL(_ url: URL) -> Bool {
        ["mp3", "m4a", "aac"].contains(url.pathExtension.lowercased())
    }

    static func suggestedTitle(from text: String?) -> String? {
        guard let text, text.utf8.count <= 65_536 else { return nil }
        let boundary = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "–—-|:«»“”\""))
        var title = text.trimmingCharacters(in: boundary)
        if let link = urlPattern.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
           let range = Range(link.range, in: title) {
            title = String(title[..<range.lowerBound]).trimmingCharacters(in: boundary)
        }
        guard title.components(separatedBy: .newlines).count == 1 else { return nil }
        for suffix in [" - YouTube", " | YouTube", " – YouTube"] where title.hasSuffix(suffix) {
            title.removeLast(suffix.count)
        }
        title = title.trimmingCharacters(in: boundary)
        let genericTitles = ["youtube", "video", "bağlantı", "paylaş", "paylaşım", "share", "link",
                             "youtube bağlantısı", "youtube video", "watch on youtube", "videoya göz at"]
        guard (2...120).contains(title.count), !genericTitles.contains(title.lowercased()),
              !title.contains("://"), !title.contains(where: { $0.isNewline }) else { return nil }
        return title
    }

    private static let urlPattern = try! NSRegularExpression(
        pattern: #"(?i)(?<![\w./@-])(?:https?://|(?:www\.|m\.)?youtube\.com/|youtu\.be/)[^\s<>"“”]+"#
    )

    private static func parseCandidate(_ candidate: String) -> MediaInput? {
        let lower = candidate.lowercased()
        let bareHosts = ["youtube.com/", "www.youtube.com/", "m.youtube.com/", "youtu.be/"]
        let value = bareHosts.contains(where: lower.hasPrefix) ? "https://" + candidate : candidate
        guard let parts = URLComponents(string: value),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, let url = parts.url else { return nil }

        let segments = parts.percentEncodedPath.split(separator: "/").map(String.init)
        let youtubeHosts = ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"]
        let embedHosts = ["youtube-nocookie.com", "www.youtube-nocookie.com"]
        if host == "youtu.be" || host == "www.youtu.be" || youtubeHosts.contains(host) || embedHosts.contains(host) {
            guard parts.port == nil else { return nil }
            let videoID: String?
            if host == "youtu.be" || host == "www.youtu.be" {
                videoID = segments.count == 1 ? segments[0] : nil
            } else if youtubeHosts.contains(host), segments == ["watch"] {
                videoID = parts.queryItems?.first(where: { $0.name == "v" })?.value
            } else if segments.count == 2, segments[0] == "embed" ||
                        (youtubeHosts.contains(host) && ["shorts", "live"].contains(segments[0])) {
                videoID = segments[1]
            } else {
                return nil
            }
            guard let videoID, isVideoID(videoID) else { return nil }
            return .youtube(videoID)
        }
        guard scheme == "https",
              isAudioURL(url) || ["mp4", "m3u8"].contains(url.pathExtension.lowercased()) else { return nil }
        return .stream(url)
    }

    private static func isVideoID(_ value: String) -> Bool {
        let allowed = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-".utf8
        return value.utf8.count == 11 && value.utf8.allSatisfy(allowed.contains)
    }
}

/// A supported link and optional title parsed from a line of shared text.
/// The input is validated locally and no network requests are made.
public struct SharedMediaLink: Equatable, Sendable {
    public let url: URL
    public let title: String?
    public let youtubeID: String?
    public var isAudio: Bool { MediaInput.isAudioURL(url) }

    public init(_ text: String) throws {
        let input = try MediaInput.parse(text)
        url = input.url
        title = MediaInput.suggestedTitle(from: text)
        switch input {
        case .youtube(let id): youtubeID = id
        case .stream: youtubeID = nil
        }
    }
}

// The two app targets share the inbox through their signed access group.
// Library clients only use the link parser above.
#if !SWIFT_PACKAGE
struct ShareInboxEntry: Codable, Equatable, Sendable {
    let id: UUID
    let created: Date
    let link: URL
    let title: String?

    static func make(_ input: MediaInput, title: String?) -> Self {
        Self(id: UUID(), created: Date(), link: input.url, title: MediaInput.suggestedTitle(from: title))
    }
}

struct ShareInboxRecord: Sendable {
    let account: String
    let group: String
    let data: Data

    var entry: ShareInboxEntry? {
        guard let entry = try? JSONDecoder().decode(ShareInboxEntry.self, from: data),
              entry.id == UUID(uuidString: account), (try? MediaInput.parse(entry.link.absoluteString)) != nil
        else { return nil }
        return entry
    }
}

enum ShareInbox {
    static func ordered(_ records: [ShareInboxRecord]) -> [(ShareInboxRecord, ShareInboxEntry)] {
        records.compactMap { record in record.entry.map { (record, $0) } }.sorted {
            if $0.1.created == $1.1.created { return $0.0.account < $1.0.account }
            return $0.1.created < $1.1.created
        }
    }

    #if os(iOS)
    private static func inboxSuffix() throws -> String {
        guard let suffix = Bundle.main.object(forInfoDictionaryKey: "CarPlayVideoKeychainSuffix") as? String,
              !suffix.isEmpty, !suffix.contains("$(") else { throw KeychainFailure(status: errSecParam) }
        return suffix
    }

    private static func query(for suffix: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: suffix + ".pending-links.v1",
         kSecAttrSynchronizable as String: false]
    }

    private struct KeychainFailure: LocalizedError {
        let status: OSStatus
        var errorDescription: String? { "Paylaşım kutusuna erişilemedi (\(status))." }
    }

    static func enqueue(_ input: MediaInput, title: String? = nil) throws {
        // Both targets list the same first/default access group in their signed entitlements.
        let entry = ShareInboxEntry.make(input, title: title)
        var values = query(for: try inboxSuffix())
        values[kSecAttrAccount as String] = entry.id.uuidString
        values[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        values[kSecValueData as String] = try JSONEncoder().encode(entry)
        let status = SecItemAdd(values as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
    }

    static func pending() throws -> [ShareInboxRecord]? {
        let suffix = try inboxSuffix()
        var lookup = query(for: suffix)
        lookup[kSecMatchLimit as String] = kSecMatchLimitAll
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        if status == errSecInteractionNotAllowed { return nil }
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement { return nil }
        #endif
        guard status == errSecSuccess else { throw KeychainFailure(status: status) }
        guard let rows = result as? [[String: Any]] else { throw KeychainFailure(status: errSecDecode) }
        return rows.compactMap { row in
            guard let group = row[kSecAttrAccessGroup as String] as? String,
                  group == suffix || group.hasSuffix("." + suffix),
                  let account = row[kSecAttrAccount as String] as? String,
                  let data = row[kSecValueData as String] as? Data else { return nil }
            return ShareInboxRecord(account: account, group: group, data: data)
        }
    }

    static func acknowledge(_ record: ShareInboxRecord) throws {
        var exact = query(for: try inboxSuffix())
        exact[kSecAttrAccessGroup as String] = record.group
        exact[kSecAttrAccount as String] = record.account
        let status = SecItemDelete(exact as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainFailure(status: status) }
    }
    #endif
}
#endif
