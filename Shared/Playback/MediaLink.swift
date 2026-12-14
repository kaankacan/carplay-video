import Foundation

public enum MediaLinkError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case webPage
    case invalidPlaylist
    case noChannels
    case requestFailed
    case storageUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return NSLocalizedString("HTTP, HTTPS, RTMP veya RTSP ile başlayan bir yayın bağlantısı gir.", comment: "")
        case .webPage: return NSLocalizedString("Bu bir web sayfası bağlantısı. Tarayıcı bölümünden açabilirsin.", comment: "")
        case .invalidPlaylist: return NSLocalizedString("Bu adres geçerli bir M3U kanal listesi veya M3U8 yayını döndürmedi.", comment: "")
        case .noChannels: return NSLocalizedString("Listede oynatılabilir kanal bağlantısı bulunamadı.", comment: "")
        case .requestFailed: return NSLocalizedString("Liste alınamadı. Bağlantını ve sağlayıcının verdiği adresi kontrol et.", comment: "")
        case .storageUnavailable: return NSLocalizedString("Kanal listeleri kaydedilemedi. Mevcut kayıtların korunuyor.", comment: "")
        }
    }
}

/// URL validation and routing hints. These methods do not open connections.
public enum MediaLink {
    public enum Engine: Equatable, Sendable { case native, vlc }

    /// Accept HTTP(S), RTMP and RTSP media links. A web page needs a browser.
    public static func parse(_ value: String) throws -> URL {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 16_384,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https", "rtmp", "rtsp"].contains(scheme),
              let host = parts.host, !host.isEmpty, !host.contains(where: { $0.isWhitespace }),
              parts.port == nil || (1...65535).contains(parts.port!),
              let url = parts.url else { throw MediaLinkError.invalidURL }
        let normalized = host.lowercased()
        if ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be"].contains(normalized) {
            throw MediaLinkError.webPage
        }
        return url
    }

    /// Accept HTTP(S) playlist URLs without embedded username or password fields.
    public static func playlistURL(_ value: String) throws -> URL {
        let url = try parse(value)
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.user == nil,
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.password == nil else {
            throw MediaLinkError.invalidURL
        }
        return url
    }

    /// Select the initial engine by URL scheme and file extension.
    public static func engine(for url: URL) -> Engine {
        if ["rtmp", "rtsp"].contains(url.scheme?.lowercased() ?? "") ||
            ["mkv", "avi", "webm", "flv", "ts"].contains(url.pathExtension.lowercased()) { return .vlc }
        return .native
    }

    /// Never put a provider's password, query token, or URL path into a label or log.
    public static func displayName(for url: URL) -> String { url.host ?? NSLocalizedString("Yayın", comment: "") }
}
