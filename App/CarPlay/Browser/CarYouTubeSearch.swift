import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct CarYouTubeSearchResult: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let channel: String
    let watchURL: URL
}

enum CarYouTubeSearchError: LocalizedError, Equatable {
    case invalidKey, accessDenied, quotaExceeded, rateLimited
    case offline, timedOut, invalidResponse, serviceUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidKey: return "YouTube API anahtarı geçersiz. Anahtarı kontrol et."
        case .accessDenied: return "YouTube aramasına erişim reddedildi. API’nin etkinliğini ve anahtarın iOS uygulama kısıtlamasını kontrol et."
        case .quotaExceeded: return "YouTube arama kotası doldu. Kota yenilendiğinde tekrar dene."
        case .rateLimited: return "Kısa sürede çok fazla arama yapıldı. Biraz bekleyip tekrar dene."
        case .offline: return "YouTube’a bağlanılamadı. İnternet bağlantını kontrol et."
        case .timedOut: return "YouTube yanıt vermedi. Bağlantını kontrol edip tekrar dene."
        case .invalidResponse: return "YouTube arama sonuçları okunamadı. Tekrar dene."
        case .serviceUnavailable: return "YouTube araması şu anda kullanılamıyor. Daha sonra tekrar dene."
        }
    }
}

struct CarYouTubeSearch: Sendable {
    private let apiKey: String?
    private let bundleID: String?
    private let session: URLSession

    init(apiKey: String? = Bundle.main.object(forInfoDictionaryKey: "YouTubeDataAPIKey") as? String,
         bundleID: String? = Bundle.main.bundleIdentifier,
         session: URLSession = .shared) {
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.apiKey = key.isEmpty || key.hasPrefix("$(") || key.hasPrefix("${") ? nil : key
        self.bundleID = bundleID
        self.session = session
    }

    func search(_ query: String) async throws -> [CarYouTubeSearchResult] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        try Task.checkCancellation()
        var url = URLComponents()
        url.scheme = "https"
        if apiKey == nil {
            url.host = "www.youtube.com"
            url.path = "/results"
            url.queryItems = [URLQueryItem(name: "search_query", value: query), URLQueryItem(name: "hl", value: "tr")]
        } else {
            url.host = "www.googleapis.com"
            url.path = "/youtube/v3/search"
            url.queryItems = [
                URLQueryItem(name: "part", value: "snippet"),
                URLQueryItem(name: "type", value: "video"),
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "videoEmbeddable", value: "true"),
                URLQueryItem(name: "videoSyndicated", value: "true"),
                URLQueryItem(name: "maxResults", value: "12"),
                URLQueryItem(name: "fields", value: "items(id/videoId,snippet(title,channelTitle))")
            ]
        }
        // A literal plus is otherwise interpreted as a space by query-string parsers.
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let endpoint = url.url else { throw CarYouTubeSearchError.invalidResponse }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let apiKey {
            request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
            request.setValue(bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        } else {
            request.httpShouldHandleCookies = false
            request.setValue("CarPlayVideo/1.0", forHTTPHeaderField: "User-Agent")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw CarYouTubeSearchError.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
                 .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff: throw CarYouTubeSearchError.offline
            default: throw CarYouTubeSearchError.serviceUnavailable
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CarYouTubeSearchError.serviceUnavailable
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw CarYouTubeSearchError.invalidResponse }
        guard http.statusCode == 200 else {
            if apiKey == nil {
                throw http.statusCode == 429 ? CarYouTubeSearchError.rateLimited : CarYouTubeSearchError.serviceUnavailable
            }
            throw Self.apiError(data, status: http.statusCode)
        }
        if apiKey == nil { return try Self.publicResults(data) }
        guard let page = try? JSONDecoder().decode(SearchPage.self, from: data) else {
            throw CarYouTubeSearchError.invalidResponse
        }
        return page.items.compactMap { item in
            Self.result(id: item.id.videoId, title: Self.displayText(item.snippet.title),
                        channel: Self.displayText(item.snippet.channelTitle))
        }
    }

    private static func result(id: String?, title: String, channel: String) -> CarYouTubeSearchResult? {
        guard let id, id.utf8.count == 11, !title.isEmpty,
              id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                                   (48...57).contains($0) || $0 == 45 || $0 == 95 }),
              let url = URL(string: "https://www.youtube.com/watch?v=" + id) else { return nil }
        return CarYouTubeSearchResult(id: id, title: title, channel: channel, watchURL: url)
    }

    /// Read the public results page as data. Only ordinary video rows in the primary results are selectable.
    private static func publicResults(_ data: Data) throws -> [CarYouTubeSearchResult] {
        typealias Object = [String: Any]
        guard data.count <= 8_000_000, let html = String(data: data, encoding: .utf8),
              let start = html.range(of: "var ytInitialData = "),
              let end = html.range(of: ";</script>", range: start.upperBound..<html.endIndex),
              let page = try? JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8)) as? Object,
              let contents = page["contents"] as? Object,
              let columns = contents["twoColumnSearchResultsRenderer"] as? Object,
              let primary = columns["primaryContents"] as? Object,
              let list = primary["sectionListRenderer"] as? Object,
              let sections = list["contents"] as? [Object] else { throw CarYouTubeSearchError.invalidResponse }
        func label(_ field: Any?) -> String {
            guard let object = field as? Object else { return "" }
            if let plain = object["simpleText"] as? String { return plain }
            return (object["runs"] as? [Object] ?? []).compactMap { $0["text"] as? String }.joined()
        }
        var matches: [CarYouTubeSearchResult] = []
        var seen = Set<String>()
        for section in sections {
            guard let group = section["itemSectionRenderer"] as? Object, let rows = group["contents"] as? [Object] else { continue }
            for row in rows {
                guard let video = row["videoRenderer"] as? Object,
                      let match = result(id: video["videoId"] as? String, title: label(video["title"]),
                                         channel: label(video["ownerText"])), seen.insert(match.id).inserted else { continue }
                matches.append(match)
                if matches.count == 12 { return matches }
            }
        }
        return matches
    }

    private struct SearchPage: Decodable {
        struct Item: Decodable {
            struct ID: Decodable { let videoId: String? }
            struct Snippet: Decodable { let title, channelTitle: String }
            let id: ID
            let snippet: Snippet
        }
        let items: [Item]
    }

    private struct ErrorEnvelope: Decodable {
        struct ErrorBody: Decodable {
            struct Entry: Decodable { let reason: String? }
            let errors, details: [Entry]?
        }
        let error: ErrorBody
    }

    private static func apiError(_ data: Data, status: Int) -> CarYouTubeSearchError {
        let body = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error
        let reasons = Set(((body?.errors ?? []) + (body?.details ?? [])).compactMap(\.reason))
        if !reasons.isDisjoint(with: ["quotaExceeded", "dailyLimitExceeded", "dailyLimitExceededUnreg"]) {
            return .quotaExceeded
        }
        if status == 429 || !reasons.isDisjoint(with: ["rateLimitExceeded", "userRateLimitExceeded"]) {
            return .rateLimited
        }
        if !reasons.isDisjoint(with: ["keyInvalid", "keyExpired", "API_KEY_INVALID", "API_KEY_EXPIRED"]) {
            return .invalidKey
        }
        if status == 401 || status == 403 { return .accessDenied }
        return .serviceUnavailable
    }

    // Search snippets may contain HTML character references. Decode text exactly once.
    private static func displayText(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(#/&(#(?:[xX][0-9A-Fa-f]{1,6}|[0-9]{1,7})|amp|apos|quot|lt|gt|nbsp);/#) { match in
            let entity = match.1
            switch entity {
            case "amp": return "&"
            case "apos": return "'"
            case "quot": return "\""
            case "lt": return "<"
            case "gt": return ">"
            case "nbsp": return "\u{00A0}"
            default:
                let hex = entity.dropFirst().first?.lowercased() == "x"
                guard let code = UInt32(entity.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                      let scalar = Unicode.Scalar(code) else { return String(match.0) }
                return String(scalar)
            }
        }
    }
}
