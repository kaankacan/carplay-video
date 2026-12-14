import CarPlay
import Foundation

@MainActor
final class CarWebReader {
    private struct Position {
        let page: CarWebPage
        var offset = 0
    }

    private enum Content {
        case text(String, String?)
        case link(String, URL)
    }

    private let isParked: () -> Bool
    private let supportsVideo: () -> Bool
    private let openMedia: (URL) -> Void
    private let load: (URL) async throws -> CarWebPage
    private weak var controller: CPInterfaceController?
    private var template: CPListTemplate?
    private var task: Task<Void, Never>?
    private var revision = UUID()
    private var current: Position?
    private var history: [Position] = []

    init(isParked: @escaping () -> Bool, supportsVideo: @escaping () -> Bool = { false },
         openMedia: @escaping (URL) -> Void = { _ in },
         load: @escaping (URL) async throws -> CarWebPage = { try await CarWebPage.load($0) }) {
        self.isParked = isParked
        self.supportsVideo = supportsVideo
        self.openMedia = openMedia
        self.load = load
    }

    func open(_ url: URL, on controller: CPInterfaceController) {
        guard isParked() else { return }
        let list = newTemplate(for: url)
        self.controller = controller
        controller.pushTemplate(list, animated: true) { [weak self, weak list] success, _ in
            guard let self, let list, self.template === list else { return }
            guard success, self.isParked() else { self.cancel(); return }
            self.navigate(to: url)
        }
    }

    func makeTemplate(for url: URL) -> CPListTemplate {
        let list = newTemplate(for: url)
        if isParked() { navigate(to: url) }
        return list
    }

    func didDisappear(_ removed: CPTemplate, on controller: CPInterfaceController) {
        guard removed === template, !controller.templates.contains(where: { $0 === removed }) else { return }
        cancel()
    }

    func cancel() {
        task?.cancel()
        task = nil
        revision = UUID()
        history.removeAll()
        current = nil
        template = nil
        controller = nil
    }

    private func newTemplate(for url: URL) -> CPListTemplate {
        cancel()
        let status = isParked() ? "Sayfa yükleniyor…" : "Önce park modunu seçin"
        let list = CPListTemplate(title: "Web sayfası", sections: [
            CPListSection(items: [info(status, detail: url.host)])
        ])
        template = list
        return list
    }

    private func isActive(_ token: UUID) -> Bool {
        guard revision == token, isParked(), let template else { return false }
        if let controller { return controller.templates.contains { $0 === template } }
        return true
    }

    private func navigate(to url: URL) {
        guard isParked(), let template else { return }
        if let current {
            history.append(current)
            if history.count > 12 { history.removeFirst() }
        }
        current = nil
        task?.cancel()
        revision = UUID()
        let token = revision
        template.trailingNavigationBarButtons = []
        display([info("Sayfa yükleniyor…", detail: url.host)])
        let load = self.load
        task = Task { @MainActor [weak self] in
            do {
                let page = try await load(url)
                guard !Task.isCancelled, let self, self.isActive(token) else { return }
                self.task = nil
                self.current = Position(page: page)
                self.renderPage()
            } catch {
                guard !Task.isCancelled, let self, self.isActive(token) else { return }
                self.task = nil
                self.renderError(error, url: url)
            }
        }
    }

    private func renderError(_ error: Error, url: URL) {
        revision = UUID()
        let detail = (error as? LocalizedError)?.errorDescription
            ?? "Adresi ve internet bağlantısını kontrol edin."
        let retry = action("Yeniden dene", detail: url.host) { $0.navigate(to: url) }
        var rows = [info("Sayfa okunamadı", detail: url.host), retry]
        if case .youtube? = try? MediaInput.parse(url.absoluteString) {
            rows.append(info("YouTube oynatıcısı", detail: "Bu görünümde çalışmaz."))
        }
        for entry in paragraphRows(detail) {
            if case let .text(title, subtitle) = entry { rows.append(info(title, detail: subtitle)) }
        }
        display(rows)
    }

    private func renderPage() {
        guard let current, let template else { return }
        revision = UUID()
        let page = current.page
        let entries = contents(of: page)
        let offerBack = !history.isEmpty
        let capacity = max(1, min(12, CPListTemplate.maximumItemCount) - 1 - (offerBack ? 1 : 0))
        let start = min(current.offset, max(0, entries.count - 1))
        let end = min(start + capacity, entries.count)
        var rows = [info(page.title, detail: page.url.host)]
        for entry in entries[start..<end] {
            switch entry {
            case let .text(first, second):
                rows.append(info(first, detail: second))
            case let .link(title, url):
                let target = CarAddressDestination(url: url, supportsVideo: supportsVideo())
                let row = action(title, detail: url.host) { reader in
                    if target == .webPage { reader.navigate(to: url) }
                    else { reader.openMedia(url) }
                }
                row.userInfo = url
                row.accessoryType = .disclosureIndicator
                target.configurePlayback(on: row)
                rows.append(row)
            }
        }
        let token = revision
        var buttons: [CPBarButton] = []
        if start > 0 {
            buttons.append(CPBarButton(title: "Önceki bölüm") { [weak self] _ in
                guard let self, self.isActive(token) else { return }
                self.current?.offset = max(0, start - capacity)
                self.renderPage()
            })
        }
        if end < entries.count {
            buttons.append(CPBarButton(title: "Sonraki bölüm") { [weak self] _ in
                guard let self, self.isActive(token) else { return }
                self.current?.offset = end
                self.renderPage()
            })
        }
        template.trailingNavigationBarButtons = buttons
        display(rows)
    }

    private func display(_ rows: [CPListItem]) {
        var visible = rows
        if !history.isEmpty {
            visible.insert(action("Önceki sayfaya dön") { reader in
                guard let previous = reader.history.popLast() else { return }
                reader.task?.cancel()
                reader.task = nil
                reader.current = previous
                reader.renderPage()
            }, at: min(1, visible.count))
        }
        template?.updateSections([CPListSection(items: Array(visible.prefix(CPListTemplate.maximumItemCount)))])
    }

    private func info(_ title: String, detail: String? = nil) -> CPListItem {
        CPListItem(text: title, detailText: detail)
    }

    private func action(_ title: String, detail: String? = nil,
                        perform: @escaping (CarWebReader) -> Void) -> CPListItem {
        let token = revision
        let item = CPListItem(text: title, detailText: detail)
        item.handler = { [weak self] _, done in
            defer { done() }
            guard let self, self.isActive(token) else { return }
            perform(self)
        }
        return item
    }

    private func contents(of page: CarWebPage) -> [Content] {
        var entries: [Content] = []
        if case .youtube? = try? MediaInput.parse(page.url.absoluteString) {
            entries.append(.text("YouTube oynatıcısı bu görünümde çalışmaz", nil))
        }
        // Alternate links and short reading rows even when the first paragraph is very long.
        let text = page.paragraphs.flatMap(paragraphRows)
        for i in 0..<max(text.count, page.links.count) {
            if i < page.links.count { entries.append(.link(page.links[i].title, page.links[i].url)) }
            if i < text.count { entries.append(text[i]) }
        }
        return entries
    }

    private func paragraphRows(_ paragraph: String) -> [Content] {
        // A car list item displays one title and one detail line. Preserve every word across rows.
        var lines: [String] = []
        var line = ""
        for word in paragraph.split(whereSeparator: { $0.isWhitespace }) {
            if !line.isEmpty, line.count + 1 + word.count > 36 {
                lines.append(line)
                line = ""
            }
            if !line.isEmpty { line += " " }
            var rest = word
            while let end = rest.index(rest.startIndex, offsetBy: 36, limitedBy: rest.endIndex), end < rest.endIndex {
                lines.append(String(rest[..<end]))
                rest = rest[end...]
            }
            line += rest
        }
        if !line.isEmpty { lines.append(line) }
        return stride(from: 0, to: lines.count, by: 2).map { index in
            .text(lines[index], index + 1 < lines.count ? lines[index + 1] : nil)
        }
    }
}
