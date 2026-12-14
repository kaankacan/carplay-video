import CoreFoundation
import Foundation
import SwiftSoup

struct CarWebPage: Sendable {
    struct Link: Equatable, Sendable {
        let title: String
        let url: URL
    }

    let url: URL
    let title: String
    let paragraphs: [String]
    let links: [Link]

    private static let maxBytes = 2 * 1024 * 1024

    static func parse(_ html: String, url: URL) throws -> CarWebPage {
        guard isPublicWebURL(url) else { throw ReaderError.address }
        guard html.utf8.count <= maxBytes else { throw ReaderError.tooLarge }
        let document = try SwiftSoup.parse(html, url.absoluteString)
        var title = compact(try document.title())
        let baseReference = try document.select("head base[href]").first()?.attr("href")
        let base = baseReference.flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
            .flatMap { isPublicWebURL($0) ? $0 : nil } ?? url

        guard let body = document.body() else { throw ReaderError.noContent }
        try body.select("script,style,template,iframe,canvas,svg,object,[hidden],[aria-hidden=true]").remove()
        for element in try body.select("[style]") {
            let style = try element.attr("style").lowercased().filter { !$0.isWhitespace }
            if style.contains("display:none") || style.contains("visibility:hidden") || style.contains("visibility:collapse") {
                try element.remove()
            }
        }
        if title.isEmpty { title = compact(try body.select("h1").first()?.text() ?? "") }
        let text = PageText()
        try body.traverse(text)
        var links: [Link] = []
        var seen = Set<URL>()
        for anchor in try body.select("a[href]") {
            let href = try anchor.attr("href").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty, !href.hasPrefix("#"),
                  let target = URL(string: href, relativeTo: base)?.absoluteURL,
                  isPublicWebURL(target), !seen.contains(target) else { continue }
            var label = compact(try anchor.text())
            if label.isEmpty { label = compact(try anchor.attr("aria-label")) }
            if label.isEmpty { label = compact(try anchor.select("img[alt]").first()?.attr("alt") ?? "") }
            if label.isEmpty { label = compact(try anchor.attr("title")) }
            guard !label.isEmpty else { continue }
            seen.insert(target)
            links.append(Link(title: String(label.prefix(240)), url: target))
            if links.count == 200 { break }
        }
        guard !text.paragraphs.isEmpty || !links.isEmpty else { throw ReaderError.noContent }
        return CarWebPage(url: url, title: title.isEmpty ? (url.host ?? url.absoluteString) : String(title.prefix(240)),
                          paragraphs: text.paragraphs, links: links)
    }

    static func load(_ url: URL) async throws -> CarWebPage {
        guard isPublicWebURL(url) else { throw ReaderError.address }
        try Task.checkCancellation()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 25
        let session = URLSession(configuration: configuration, delegate: ReaderRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("text/html, application/xhtml+xml", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, let finalURL = http.url, isPublicWebURL(finalURL) else {
            throw ReaderError.address
        }
        guard (200..<300).contains(http.statusCode) else { throw ReaderError.http(http.statusCode) }
        guard ["text/html", "application/xhtml+xml"].contains(http.mimeType?.lowercased() ?? "") else {
            throw ReaderError.format
        }
        guard http.expectedContentLength <= Int64(maxBytes) else { throw ReaderError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw ReaderError.tooLarge }
            if data.count.isMultiple(of: 16_384) { try Task.checkCancellation() }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try parse(decode(data, declared: http.textEncodingName), url: finalURL)
    }

    static func isPublicWebURL(_ url: URL) -> Bool {
        BrowserAddress.isWebURL(url)
    }

    fileprivate static func compact(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func decode(_ data: Data, declared: String?) -> String {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]),
           let decoded = String(data: data, encoding: .utf16) { return decoded }
        if data.starts(with: [0xef, 0xbb, 0xbf]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        let header = String(decoding: data.prefix(4096), as: UTF8.self)
        let meta = header.range(of: #"(?i)<meta\b[^>]*?\bcharset\s*=\s*["']?\s*([\w.-]+)"#,
                                options: .regularExpression).map { header[$0].split(separator: "=").last ?? "" }
        for name in [declared, meta.map(String.init)].compactMap({ $0 }) {
            let token = name.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
            let encoding = CFStringConvertIANACharSetNameToEncoding(token as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
                return text
            }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
    }
}

private final class PageText: NodeVisitor {
    private(set) var paragraphs: [String] = []
    private var buffer = ""
    private var remainingCharacters = 48_000

    func head(_ node: Node, _ depth: Int) {
        if let text = node as? TextNode {
            if remainingCharacters > 0, paragraphs.count < 200 { buffer += text.getWholeText() }
        } else if let element = node as? Element, element.isBlock() || element.tagName() == "br" {
            flush()
        }
    }

    func tail(_ node: Node, _ depth: Int) {
        if let element = node as? Element, element.isBlock() || depth == 0 { flush() }
    }

    private func flush() {
        let paragraph = CarWebPage.compact(buffer)
        buffer = ""
        guard !paragraph.isEmpty, remainingCharacters > 0, paragraphs.count < 200 else { return }
        if paragraph.count > remainingCharacters {
            paragraphs.append(String(paragraph.prefix(remainingCharacters)) + "…")
            remainingCharacters = 0
        } else {
            paragraphs.append(paragraph)
            remainingCharacters -= paragraph.count
        }
    }
}

private enum ReaderError: LocalizedError {
    case address, tooLarge, format, noContent, http(Int)

    var errorDescription: String? {
        switch self {
        case .address: return "Kullanıcı adı veya parola içermeyen bir HTTP veya HTTPS adresi girin."
        case .tooLarge: return "Bu sayfa araç okuyucusu için çok büyük."
        case .format: return "Bu adres bir HTML sayfası döndürmedi."
        case .noContent: return "Sayfa okunabilir metin veya bağlantı göndermedi. İçeriği JavaScript ile yüklüyor olabilir."
        case .http(let code): return "Site sayfayı açmadı (HTTP \(code))."
        }
    }
}

private final class ReaderRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, BrowserAddress.isWebURL(url) else { completionHandler(nil); return }
        completionHandler(request)
    }
}
