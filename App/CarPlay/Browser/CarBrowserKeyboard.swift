import UIKit

@MainActor
final class CarBrowserKeyboard: UIView {
    private let submit: (String) -> Bool
    private let cancel: () -> Void
    private let value = UIButton(type: .custom)
    private let rows = UIStackView()
    private let actionTitle: String
    private let offersDomain: Bool
    private var text: String
    private var replaceOnType: Bool
    private var symbols = false
    private var accents = false
    private var uppercase = false
    private let placeholder: String

    init(initial: String, placeholder: String, actionTitle: String,
         submit: @escaping (String) -> Bool, cancel: @escaping () -> Void) {
        self.actionTitle = actionTitle
        self.text = initial
        self.replaceOnType = !initial.isEmpty
        self.placeholder = NSLocalizedString(placeholder, comment: "Car keyboard hint")
        self.offersDomain = actionTitle == "Git" || placeholder.contains("bağlantı")
        self.submit = submit
        self.cancel = cancel
        super.init(frame: .zero)
        // Keep the overlay full-sized so taps cannot reach the page behind the compact pad.
        backgroundColor = UIColor.black.withAlphaComponent(0.52)
        accessibilityViewIsModal = true

        let panel = UIView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.accessibilityIdentifier = "carWindow.keyboard.panel"
        panel.backgroundColor = CarDashboardPalette.surface
        panel.layer.cornerRadius = 15
        panel.layer.cornerCurve = .continuous
        panel.layer.borderColor = CarDashboardPalette.stroke.cgColor
        panel.layer.borderWidth = 0.5
        addSubview(panel)

        value.accessibilityIdentifier = "carWindow.keyboard.value"
        value.accessibilityLabel = self.placeholder
        value.isAccessibilityElement = true
        value.contentHorizontalAlignment = .leading
        value.titleLabel?.lineBreakMode = .byTruncatingHead
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        value.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let dismiss = key("Vazgeç", id: "keyboard.cancel", symbol: "xmark") { [weak self] in self?.cancel() }
        let clear = key("Temizle", id: "keyboard.clear", symbol: "xmark.circle.fill") { [weak self] in
            self?.text = ""
            self?.replaceOnType = false
            self?.refreshValue()
        }
        clear.configuration?.baseForegroundColor = CarDashboardPalette.muted
        clear.configuration?.baseBackgroundColor = .clear
        // Tapping the selection places the insertion point at the end of the old address.
        value.addAction(UIAction { [weak self] _ in self?.editExisting() }, for: .touchUpInside)
        value.titleLabel?.adjustsFontSizeToFitWidth = true
        value.titleLabel?.minimumScaleFactor = 0.8
        value.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        let field = UIStackView(arrangedSubviews: [value, clear])
        field.backgroundColor = CarDashboardPalette.ink
        field.layer.cornerRadius = 10
        field.layer.borderWidth = 0.7
        field.layer.borderColor = CarDashboardPalette.accent.withAlphaComponent(0.52).cgColor
        field.isLayoutMarginsRelativeArrangement = true
        field.directionalLayoutMargins = .init(top: 0, leading: 10, bottom: 0, trailing: 0)
        dismiss.widthAnchor.constraint(equalToConstant: 42).isActive = true
        clear.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let header = UIStackView(arrangedSubviews: [dismiss, field])
        header.spacing = 5
        header.heightAnchor.constraint(equalToConstant: 36).isActive = true
        rows.axis = .vertical
        rows.spacing = 4
        rows.distribution = .fillEqually
        let layout = UIStackView(arrangedSubviews: [header, rows])
        layout.axis = .vertical
        layout.spacing = 6
        layout.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(layout)
        // Keep the pad as wide as the safe area allows (up to 760 pt).
        // Its width must take precedence over the buttons' intrinsic sizes.
        let preferredWidth = panel.widthAnchor.constraint(equalTo: widthAnchor, constant: -12)
        let preferredHeight = panel.heightAnchor.constraint(equalToConstant: 224)
        preferredWidth.priority = .init(999)
        preferredHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            preferredWidth, preferredHeight,
            panel.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            panel.heightAnchor.constraint(lessThanOrEqualToConstant: 224),
            panel.centerXAnchor.constraint(equalTo: centerXAnchor),
            panel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 6),
            panel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            panel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 3),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            layout.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 6),
            layout.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -6),
            layout.topAnchor.constraint(equalTo: panel.topAnchor, constant: 6),
            layout.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -6)
        ])
        refreshValue()
        rebuild()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func editExisting() {
        replaceOnType = false
        refreshValue()
    }

    private func key(_ title: String, id: String, symbol: String? = nil,
                     primary: Bool = false, action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        let label = id.hasPrefix("key.") ? title : NSLocalizedString(title, comment: "Car keyboard key")
        config.title = symbol == nil || id == "keyboard.submit" ? label : nil
        config.image = symbol.flatMap { UIImage(systemName: $0) }
        config.preferredSymbolConfigurationForImage = .init(pointSize: 13, weight: .semibold)
        config.imagePadding = 4
        config.contentInsets = .init(top: 0, leading: 2, bottom: 0, trailing: 2)
        config.cornerStyle = .fixed
        config.background.cornerRadius = 8
        config.baseBackgroundColor = primary ? CarDashboardPalette.accent :
            UIColor(white: id.hasPrefix("key.") || id == "keyboard.space" ? 0.19 : 0.12, alpha: 1)
        config.baseForegroundColor = primary ? CarDashboardPalette.ink : .white
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var style = attributes
            style.font = .systemFont(ofSize: id.hasPrefix("key.") ? 16 : 13, weight: primary ? .bold : .medium)
            return style
        }
        let button = UIButton(configuration: config)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.68
        button.titleLabel?.numberOfLines = 1
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.accessibilityIdentifier = "carWindow." + id
        button.accessibilityLabel = label
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func addRow(_ buttons: [UIButton]) {
        let line = UIStackView(arrangedSubviews: buttons)
        line.distribution = .fillEqually
        line.spacing = 4
        rows.addArrangedSubview(line)
    }

    private func insert(_ addition: String) {
        if replaceOnType { text = ""; replaceOnType = false }
        text += addition
        refreshValue()
    }

    private func refreshValue() {
        value.setTitle(text.isEmpty ? placeholder : text, for: .normal)
        let color = text.isEmpty ? CarDashboardPalette.muted : (replaceOnType ? CarDashboardPalette.accent : .white)
        value.setTitleColor(color, for: .normal)
        value.accessibilityValue = text
    }

    var keyboardLanguage = String(Bundle.main.preferredLocalizations.first?.prefix(2) ?? "tr") {
        didSet { if oldValue != keyboardLanguage { rebuild() } }
    }

    private func rebuild() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let language = keyboardLanguage
        let letters: [String]
        switch language {
        case "tr": letters = ["qwertyuıopğü", "asdfghjklşi", "zxcvbnmöç./"]
        case "de": letters = ["qwertzuiopü", "asdfghjklöä", "yxcvbnmß./"]
        case "fr": letters = ["azertyuiop", "qsdfghjklm", "wxcvbnçé./"]
        case "es": letters = ["qwertyuiop", "asdfghjklñ", "zxcvbnm./"]
        case "pt": letters = ["qwertyuiop", "asdfghjklç", "zxcvbnm./"]
        default: letters = ["qwertyuiop", "asdfghjkl", "zxcvbnm./"]
        }
        let layouts = accents
            ? ["áàâäãåæéèêë", "íìîïóòôöõøœ", "úùûüñçßÿ¿¡"]
            : (symbols
            ? ["1234567890", "-_~:?#[]@%/.", "!$&'()*+,;="]
            : letters)
        let locale = language == "tr" ? Locale(identifier: "tr_TR") : Locale(identifier: "en_US_POSIX")
        for line in layouts {
            addRow(line.map { char in
                let original = String(char)
                let letter = uppercase && !symbols ? original.uppercased(with: locale) : original
                return key(letter, id: "key." + letter) { [weak self] in self?.insert(letter) }
            })
        }
        let toggle = key(symbols || accents ? "ABC" : "123", id: "keyboard.symbols") { [weak self] in
            guard let self else { return }
            if self.accents { self.accents = false; self.symbols = false } else { self.symbols.toggle() }
            self.rebuild()
        }
        let shift = key("Büyük harf", id: "keyboard.shift", symbol: uppercase ? "shift.fill" : "shift", primary: uppercase && !symbols) { [weak self] in
            guard let self else { return }
            self.uppercase.toggle()
            self.rebuild()
        }
        let accented = key("ÀÉ", id: "keyboard.accents") { [weak self] in
            guard let self else { return }
            self.accents = true
            self.symbols = false
            self.rebuild()
        }
        let modifier = symbols ? accented : shift
        if uppercase && !symbols {
            shift.accessibilityTraits.insert(.selected)
        }
        shift.accessibilityLabel = String(localized: "Büyük veya küçük harf")
        let space = key("Boşluk", id: "keyboard.space") { [weak self] in self?.insert(" ") }
        let erase = key("Sil", id: "keyboard.delete", symbol: "delete.left") { [weak self] in
            guard let self else { return }
            if self.replaceOnType { self.text = "" }
            else if !self.text.isEmpty { self.text.removeLast() }
            self.replaceOnType = false
            self.refreshValue()
        }
        let go = key(actionTitle, id: "keyboard.submit", symbol: "return", primary: true) { [weak self] in
            guard let self else { return }
            if !self.submit(self.text) {
                self.refreshValue()
                self.value.setTitleColor(.systemOrange, for: .normal)
            }
        }
        let line = UIStackView()
        line.spacing = 4
        for button in [toggle, modifier] { line.addArrangedSubview(button) }
        line.addArrangedSubview(space)
        if offersDomain {
            let domain = key(".com", id: "keyboard.domain") { [weak self] in self?.insert(".com") }
            line.addArrangedSubview(domain)
            domain.widthAnchor.constraint(equalTo: line.widthAnchor, multiplier: 0.14).isActive = true
        }
        line.addArrangedSubview(erase)
        line.addArrangedSubview(go)
        rows.addArrangedSubview(line)
        for button in [toggle, modifier, erase] {
            button.widthAnchor.constraint(equalTo: line.widthAnchor, multiplier: 0.115).isActive = true
        }
        // Keep Return easy to hit on narrower displays. Space absorbs the difference.
        let returnWidth = go.widthAnchor.constraint(equalTo: line.widthAnchor, multiplier: 0.21)
        returnWidth.priority = .init(998)
        let minimum = go.widthAnchor.constraint(greaterThanOrEqualToConstant: 82)
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        NSLayoutConstraint.activate([minimum, returnWidth])
    }
}
