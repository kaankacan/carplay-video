import CarPlay
import XCTest
@testable import CarPlayVideo

@MainActor
private func waitForRow(_ list: CPListTemplate, timeout: TimeInterval = 4,
                        matching: (CPListItem) -> Bool) async throws -> CPListItem {
    let deadline = Date().addingTimeInterval(timeout)
    repeat {
        let rows = list.sections.flatMap { $0.items.compactMap { $0 as? CPListItem } }
        if let row = rows.first(where: matching) { return row }
        try await Task.sleep(nanoseconds: 40_000_000)
    } while Date() < deadline
    let visible = list.sections.flatMap { $0.items.compactMap { ($0 as? CPListItem)?.text } }
    throw NSError(domain: "CarWebReaderTests", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "Timed out waiting for a row. Visible rows: \(visible)"
    ])
}

@MainActor
private func tap(_ row: CPListItem) throws {
    let select = try XCTUnwrap(row.handler)
    var completions = 0
    select(row) { completions += 1 }
    XCTAssertEqual(completions, 1)
}

final class CarWebReaderTests: XCTestCase {
    @MainActor
    func testRealHTMLLinkSelectionReplacesPageAndBackRestoresIt() async throws {
        let first = try XCTUnwrap(URL(string: "https://example.org/park/start"))
        let second = try XCTUnwrap(URL(string: "https://example.org/park/next?q=1&lang=tr"))
        var requested: [URL] = []
        var parked = true
        let reader = CarWebReader(isParked: { parked }, load: { url in
            requested.append(url)
            let html = url == first
                ? "<title>İlk sayfa</title><p>Merhaba.</p><a href='next?q=1&amp;lang=tr'>Haberi oku</a>"
                : "<title>İkinci sayfa</title><p>Haber burada.</p>"
            return try CarWebPage.parse(html, url: url)
        })
        defer { reader.cancel() }
        let list = reader.makeTemplate(for: first)
        let link = try await waitForRow(list) { $0.text == "Haberi oku" }
        XCTAssertEqual(link.userInfo as? URL, second)
        try tap(link)
        let title = try await waitForRow(list) { $0.text == "İkinci sayfa" }
        XCTAssertEqual(title.detailText, second.host)
        _ = try await waitForRow(list) { $0.text == "Haber burada." }
        let back = try await waitForRow(list) { $0.text == "Önceki sayfaya dön" }
        try tap(back)
        _ = try await waitForRow(list) { $0.text == "İlk sayfa" }
        try tap(link)  // A row retained from before the navigation must be stale.
        let restored = try await waitForRow(list) { $0.text == "Haberi oku" }
        parked = false
        try tap(restored)
        await Task.yield()
        XCTAssertEqual(requested, [first, second])
    }

    @MainActor
    func testRetryRepeatsFailedRequestWithoutOpeningThePhone() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/reader"))
        var attempts = 0
        let reader = CarWebReader(isParked: { true }, load: { address in
            XCTAssertEqual(address, url)
            attempts += 1
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            return try CarWebPage.parse("<title>Tekrar açık</title><p>Merhaba.</p>", url: address)
        })
        defer { reader.cancel() }
        let list = reader.makeTemplate(for: url)
        let retry = try await waitForRow(list) { $0.text == "Yeniden dene" }
        try tap(retry)
        _ = try await waitForRow(list) { $0.text == "Tekrar açık" }
        XCTAssertEqual(attempts, 2)
    }

    func testHTMLBaseEntitiesAndUnsupportedLinks() throws {
        let origin = try XCTUnwrap(URL(string: "https://example.org/news/article"))
        let html = """
        <head><title>Gün &amp; Gece</title><base href="/docs/"></head>
        <body><p>Bugünün haberleri.</p><script>secret_placeholder</script>
        <a href="second.html">Devam &amp; bilgi</a><a href="javascript:void(0)">Düğme</a>
        <a href="mailto:desk@example.org">Posta</a></body>
        """
        let page = try CarWebPage.parse(html, url: origin)
        XCTAssertEqual(page.url, origin)
        XCTAssertEqual(page.title, "Gün & Gece")
        XCTAssertTrue(page.paragraphs.joined().contains("Bugünün haberleri."))
        XCTAssertFalse(page.paragraphs.joined().contains("secret_placeholder"))
        XCTAssertEqual(page.links.map(\.url.absoluteString), ["https://example.org/docs/second.html"])
        XCTAssertEqual(page.links.first?.title, "Devam & bilgi")
    }
}

final class CarWebReaderLiveTests: XCTestCase {
    @MainActor
    func testLiveSiteLinkThenObserveYouTube() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CARPLAYVIDEO_LIVE_YOUTUBE_WEB_TEST"] == "reader",
                          "Select the reader trial to contact live sites.")
        let reader = CarWebReader(isParked: { true })
        defer { reader.cancel() }
        let list = reader.makeTemplate(for: CarBrowser.examplePageURL)
        let link = try await waitForRow(list, timeout: 50) { $0.text?.lowercased() == "hypermedia" && $0.handler != nil }
        let target = try XCTUnwrap(link.userInfo as? URL)
        XCTAssertEqual(target.lastPathComponent, "WhatIs.html")
        try tap(link)
        let title = try await waitForRow(list, timeout: 50) { $0.text?.lowercased() == "what is hypertext?" }
        print("CARPLAYVIDEO_READER_LIVE link=hypermedia destination=\(target.absoluteString) title=\(title.text ?? "")")

        // Log what this region's public YouTube site returned. Its dynamic catalog and player
        // are not a deterministic fixture, so their availability is an observation.
        let youtube = try XCTUnwrap(URL(string: "https://youtube.com/"))
        var result: Result<CarWebPage, Error>?
        let youtubeReader = CarWebReader(isParked: { true }, load: { url in
            do {
                let page = try await CarWebPage.load(url)
                result = .success(page)
                return page
            } catch {
                result = .failure(error)
                throw error
            }
        })
        defer { youtubeReader.cancel() }
        let youtubeList = youtubeReader.makeTemplate(for: youtube)
        _ = try await waitForRow(youtubeList, timeout: 50) { row in
            switch result {
            case let .success(page)?: return row.text == page.title && row.detailText == page.url.host
            case .failure?: return row.text == "Sayfa okunamadı"
            case nil: return false
            }
        }
        switch try XCTUnwrap(result) {
        case let .success(page):
            let watchLinks = page.links.filter { $0.url.path == "/watch" }
            print("CARPLAYVIDEO_READER_LIVE youtube url=\(page.url.absoluteString) title=\(page.title) links=\(page.links.count) watchLinks=\(watchLinks.count)")
        case let .failure(error):
            print("CARPLAYVIDEO_READER_LIVE youtube unavailable: \(error.localizedDescription)")
        }
    }
}
