import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Every request is intercepted by this URLProtocol. No API credentials or network are needed.
private final class SearchFixture: URLProtocol, @unchecked Sendable {
    static let fullQuery = "C++ & Türkçe #müzik?"
    static let testKey = "offline-test-placeholder"
    static let testBundle = "example.carplayvideo.tests"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = parts.queryItems else { preconditionFailure("Missing search URL") }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if url.host == "www.youtube.com" {
            precondition(url.path == "/results" && !request.httpShouldHandleCookies)
            precondition(request.value(forHTTPHeaderField: "X-Goog-Api-Key") == nil)
            precondition(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)
            let body: String
            switch value("search_query") {
            case Self.fullQuery:
                let video = #"{"videoRenderer":{"videoId":"aB_12-CD34x","title":{"runs":[{"text":"Müzik"}]},"ownerText":{"simpleText":"Kanal"}}}"#
                let page = #"{"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"sectionListRenderer":{"contents":[{"itemSectionRenderer":{"contents":[{"playlistRenderer":{}},\#(video),\#(video)]}}]}}}}}"#
                body = "<script>var ytInitialData = " + page + ";</script>"
            case "consent": body = "<html>Consent required</html>"
            default: preconditionFailure("Unexpected public query")
            }
            respond(status: 200, body: body, type: "text/html", url: url)
            return
        }
        precondition(url.scheme == "https" && url.host == "www.googleapis.com" && url.path == "/youtube/v3/search")
        precondition(request.httpMethod == "GET" && value("key") == nil)
        precondition(request.value(forHTTPHeaderField: "X-Goog-Api-Key") == Self.testKey)
        precondition(request.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == Self.testBundle)
        precondition(value("part") == "snippet" && value("type") == "video")
        precondition(value("videoEmbeddable") == "true" && value("videoSyndicated") == "true")
        precondition(parts.percentEncodedQuery?.contains("+") == false)
        let status: Int
        let json: String
        switch value("q") {
        case Self.fullQuery:
            status = 200
            json = #"""
                {"items":[
                    {"id":{"videoId":"aB_12-CD34x"},"snippet":{"title":"İzle &amp; dinle &#x1F3B5; &amp;quot;","channelTitle":"Ali&#39;nin kanalı"}},
                    {"id":{"videoId":"bad&v=other"},"snippet":{"title":"Invalid","channelTitle":"Invalid"}}
                ]}
                """#
        case "empty":
            (status, json) = (200, #"{"items":[]}"#)
        case "invalid":
            (status, json) = (400, #"{"error":{"details":[{"reason":"API_KEY_INVALID"}]}}"#)
        case "restricted":
            (status, json) = (403, #"{"error":{"details":[{"reason":"API_KEY_IOS_APP_BLOCKED"}]}}"#)
        case "quota":
            (status, json) = (403, #"{"error":{"errors":[{"reason":"quotaExceeded"}]}}"#)
        case "rate":
            (status, json) = (429, #"{"error":{}}"#)
        case "broken":
            (status, json) = (200, "{}")
        case "unavailable":
            (status, json) = (503, "{}")
        case "offline", "cancelled", "timeout":
            let code: URLError.Code
            switch value("q") {
            case "offline": code = .notConnectedToInternet
            case "cancelled": code = .cancelled
            default: code = .timedOut
            }
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        default: preconditionFailure("Unexpected search request")
        }
        respond(status: status, body: json, type: "application/json", url: url)
    }

    private func respond(status: Int, body: String, type: String, url: URL) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
private struct CarYouTubeSearchTests {
    static func requireError(_ expected: CarYouTubeSearchError, service: CarYouTubeSearch, query: String) async throws {
        do {
            _ = try await service.search(query)
            preconditionFailure("Expected a search error")
        } catch let error as CarYouTubeSearchError {
            precondition(error == expected && !(error.errorDescription ?? "").isEmpty, "Unexpected search error")
        }
    }

    static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SearchFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        func service(_ key: String?) -> CarYouTubeSearch {
            CarYouTubeSearch(apiKey: key, bundleID: SearchFixture.testBundle, session: session)
        }
        let client = service(" " + SearchFixture.testKey + "\n")
        let result = try await client.search("  " + SearchFixture.fullQuery + "\n")
        precondition(result.count == 1 && result[0].id == "aB_12-CD34x")
        precondition(result[0].title == "İzle & dinle 🎵 &quot;" && result[0].channel == "Ali'nin kanalı")
        precondition(result[0].watchURL.absoluteString == "https://www.youtube.com/watch?v=aB_12-CD34x")
        let emptyQuery = try await service(nil).search(" \n ")
        let noResults = try await client.search("empty")
        precondition(emptyQuery.isEmpty && noResults.isEmpty)
        for key in [nil, "", "   ", "$(YOUTUBE_DATA_API_KEY)", "${YOUTUBE_DATA_API_KEY}"] as [String?] {
            let publicResults = try await service(key).search(SearchFixture.fullQuery)
            precondition(publicResults.count == 1 && publicResults.first?.title == "Müzik")
            precondition(publicResults.first?.channel == "Kanal" && publicResults.first?.id == "aB_12-CD34x")
        }
        try await requireError(.invalidResponse, service: service(nil), query: "consent")
        let cases: [(String, CarYouTubeSearchError)] = [
            ("invalid", .invalidKey), ("restricted", .accessDenied),
            ("quota", .quotaExceeded), ("rate", .rateLimited), ("broken", .invalidResponse),
            ("offline", .offline), ("timeout", .timedOut), ("unavailable", .serviceUnavailable)
        ]
        for (query, error) in cases {
            try await requireError(error, service: client, query: query)
        }
        do {
            _ = try await client.search("cancelled")
            preconditionFailure("Cancellation must propagate to the car UI")
        } catch is CancellationError {}
        print("CarYouTubeSearch tests passed")
    }
}
