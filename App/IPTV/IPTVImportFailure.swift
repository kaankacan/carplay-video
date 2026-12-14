import Foundation

/// Keep only the reason. Provider errors and response bodies can include
/// subscription keys, account names and signed playback addresses.
enum IPTVImportFailure: LocalizedError, Equatable, Sendable {
    case denied, missing, timeout, offline, rateLimited, server, webPage, insecure

    var canRetry: Bool {
        switch self {
        case .timeout, .offline, .rateLimited, .server: return true
        case .denied, .missing, .webPage, .insecure: return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .denied:
            return String(localized: "Listeye erişim reddedildi. Erişim bilgilerini sağlayıcınla kontrol et.")
        case .missing:
            return String(localized: "Liste bulunamadı veya bağlantının süresi doldu. Sağlayıcından yeni bir M3U bağlantısı iste.")
        case .timeout:
            return String(localized: "Liste indirilirken zaman aşımı oldu. Bağlantını kontrol edip tekrar dene.")
        case .offline:
            return String(localized: "Ağ bağlantısı yok veya kesildi. İnternete bağlanıp tekrar dene.")
        case .rateLimited:
            return String(localized: "Sağlayıcının istek sınırına ulaşıldı. Biraz bekleyip tekrar dene.")
        case .server:
            return String(localized: "Liste sunucusu şu an yanıt veremiyor. Adresi kontrol edip daha sonra tekrar dene.")
        case .webPage:
            return String(localized: "Bu bağlantı bir web sayfası açıyor. Sağlayıcından doğrudan M3U bağlantısı iste.")
        case .insecure:
            return String(localized: "Güvenli bağlantı kurulamadı. Sağlayıcından geçerli bir HTTPS bağlantısı iste.")
        }
    }

    static func classify(_ error: Error) -> Self? {
        if let failure = error as? Self { return failure }
        guard let urlError = error as? URLError else { return nil }
        switch urlError.code {
        case .userAuthenticationRequired, .userCancelledAuthentication: return .denied
        case .resourceUnavailable, .fileDoesNotExist: return .missing
        case .timedOut: return .timeout
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed,
             .internationalRoamingOff, .callIsActive: return .offline
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .badServerResponse: return .server
        case .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed,
             .serverCertificateHasBadDate, .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .clientCertificateRejected, .clientCertificateRequired: return .insecure
        default: return nil
        }
    }

    static func validate(status: Int, mimeType: String?) throws {
        // Check status first. Many servers send an HTML page for 401 and 5xx.
        switch status {
        case 401, 403: throw Self.denied
        case 404, 410: throw Self.missing
        case 408: throw Self.timeout
        case 429: throw Self.rateLimited
        case 500...599: throw Self.server
        case 200...299: break
        default: throw MediaLinkError.requestFailed
        }
        if let mime = mimeType?.lowercased(), mime == "text/html" || mime == "application/xhtml+xml" {
            throw Self.webPage
        }
    }

    static func rejectWebPage(_ data: Data) throws {
        // Login portals sometimes respond with 200 text/plain. Inspect a
        // bounded prefix only, never log or render the server's message.
        let prefix = String(decoding: data.prefix(1024), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            .lowercased()
        guard prefix.hasPrefix("<") else { return }
        if ["<!doctype html", "<html", "<head", "<body", "<form", "<script"].contains(where: { prefix.contains($0) }) {
            throw Self.webPage
        }
    }
}
