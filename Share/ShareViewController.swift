import UIKit
import UniformTypeIdentifiers

@MainActor
final class ShareViewController: UIViewController {
    private let heading = UILabel()
    private let message = UILabel()
    private let saveButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .system)
    private var selected: MediaInput?
    private var selectedTitle: String?
    private var reading: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        preferredContentSize = CGSize(width: 420, height: 310)
        heading.font = .preferredFont(forTextStyle: .title2)
        heading.text = "CarPlayVideo’ya ekle"
        message.font = .preferredFont(forTextStyle: .body)
        message.textColor = .secondaryLabel
        message.text = "Bağlantı okunuyor…"
        for label in [heading, message] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        saveButton.configuration = .filled()
        saveButton.setTitle("Arşive ekle", for: .normal)
        saveButton.isEnabled = false
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        closeButton.setTitle("Kapat", for: .normal)
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)

        let scroll = UIScrollView()
        let stack = UIStackView(arrangedSubviews: [heading, message, saveButton, closeButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            saveButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])

        let entries = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        reading = Task { [weak self] in
            let selection = await Self.firstSupportedLink(in: entries)
            guard !Task.isCancelled, let self else { return }
            self.selected = selection?.input
            self.selectedTitle = selection?.title
            self.saveButton.isEnabled = selection != nil
            switch selection?.input {
            case .youtube(let id):
                self.message.text = selection?.title ?? ("YouTube · " + id)
            case .stream(let url):
                self.message.text = (selection?.title ?? url.lastPathComponent) + "\n" + (url.host ?? "")
            case nil:
                self.message.text = MediaInputError.unsupportedLink.localizedDescription
                self.saveButton.isHidden = true
            }
        }
    }

    private struct LinkSelection {
        let input: MediaInput
        let title: String?
    }

    private static func firstSupportedLink(in entries: [NSExtensionItem]) async -> LinkSelection? {
        for entry in entries {
            let content = entry.attributedContentText?.string
            var title = MediaInput.suggestedTitle(from: entry.attributedTitle?.string) ?? MediaInput.suggestedTitle(from: content)
            var input: MediaInput?
            for provider in entry.attachments ?? [] {
                for type in [UTType.url, .plainText, .text] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                    if Task.isCancelled { return nil }
                    guard let raw = await read(provider, type: type) else { continue }
                    if input == nil { input = try? MediaInput.parse(raw) }
                    if title == nil && type != .url { title = MediaInput.suggestedTitle(from: raw) }
                    if let input, let title { return LinkSelection(input: input, title: title) }
                }
            }
            if let input { return LinkSelection(input: input, title: title) }
            if let content, let input = try? MediaInput.parse(content) { return LinkSelection(input: input, title: title) }
        }
        return nil
    }

    private static func read(_ provider: NSItemProvider, type: UTType) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                let text: String?
                switch item {
                case let url as URL: text = url.absoluteString
                case let string as String: text = string
                case let attributed as NSAttributedString: text = attributed.string
                case let data as Data where data.count <= 65_536: text = String(data: data, encoding: .utf8)
                default: text = nil
                }
                continuation.resume(returning: text)
            }
        }
    }

    @objc private func save() {
        guard let selected else { return }
        do {
            try ShareInbox.enqueue(selected, title: selectedTitle)
            self.selected = nil
            heading.text = "Bağlantı kaydedildi"
            message.text = "CarPlayVideo’yu açtığında bağlantıyı arşivinde bulacaksın."
            saveButton.isHidden = true
            closeButton.setTitle("Bitti", for: .normal)
            UIAccessibility.post(notification: .layoutChanged, argument: heading)
        } catch {
            message.text = error.localizedDescription
            saveButton.setTitle("Yeniden dene", for: .normal)
            UIAccessibility.post(notification: .announcement, argument: message.text)
        }
    }

    @objc private func close() {
        reading?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
    }
}
