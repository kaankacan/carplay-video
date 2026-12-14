import UIKit

@MainActor
final class CarKeyboardOverlay {
    private let host: UIView
    private let content: UIView
    private var keyboard: CarBrowserKeyboard?
    private var onCancel: (() -> Void)?

    var isPresented: Bool { keyboard != nil }

    init(host: UIView, content: UIView) {
        self.host = host
        self.content = content
    }

    func present(initial: String, placeholder: String, actionTitle: String,
                 submit: @escaping (String) -> Bool) {
        guard !isPresented else { return }
        let pad = CarBrowserKeyboard(initial: initial, placeholder: placeholder, actionTitle: actionTitle,
                                     submit: submit, cancel: { [weak self] in self?.dismiss() })
        keyboard = pad
        pad.overrideUserInterfaceStyle = .dark
        pad.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(pad)
        let guide = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pad.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            pad.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            pad.topAnchor.constraint(equalTo: guide.topAnchor),
            pad.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
        content.accessibilityElementsHidden = true
    }

    func dismiss() {
        guard let keyboard else { return }
        keyboard.removeFromSuperview()
        self.keyboard = nil
        content.accessibilityElementsHidden = false
        let cancelled = onCancel
        onCancel = nil
        cancelled?()
    }

    func requestText(_ title: String, completion: @escaping (String?) -> Void) {
        guard !isPresented else { completion(nil); return }
        onCancel = { completion(nil) }
        present(initial: "", placeholder: title, actionTitle: title.hasSuffix("ara") ? "Ara" : "Tamam") { [weak self] value in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self, !text.isEmpty else { return false }
            self.onCancel = nil
            self.dismiss()
            completion(text)
            return true
        }
    }
}
