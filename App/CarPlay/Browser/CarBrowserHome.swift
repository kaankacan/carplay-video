import UIKit

@MainActor
final class CarBrowserHome: UIView {
    private let open: (URL) -> Void
    private let catalog = UIScrollView()
    private let content = UIStackView()
    private var grids: [(ShortcutSection, UIStackView)] = []
    private var columns = 0
    private let backdrop = CAGradientLayer()

    init(open: @escaping (URL) -> Void, address: @escaping () -> Void,
         mode: @escaping () -> Void,
         channels: (() -> Void)? = nil, playLink: (() -> Void)? = nil) {
        self.open = open
        super.init(frame: .zero)
        accessibilityIdentifier = "carWindow.home"
        overrideUserInterfaceStyle = .dark
        backgroundColor = CarDashboardPalette.ink
        backdrop.colors = [CarDashboardPalette.accent.withAlphaComponent(0.065).cgColor,
                           CarDashboardPalette.ink.cgColor]
        backdrop.startPoint = CGPoint(x: 0, y: 0)
        backdrop.endPoint = CGPoint(x: 0.6, y: 0.85)
        layer.insertSublayer(backdrop, at: 0)
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let modeButton = utilityButton(String(localized: "Modu değiştir"), symbol: "slider.horizontal.3", id: "mode", action: mode)
        let search = searchButton(action: address)
        search.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let header = UIStackView(arrangedSubviews: [search, modeButton])
        header.spacing = 6
        header.heightAnchor.constraint(equalToConstant: 36).isActive = true
        catalog.accessibilityIdentifier = "carWindow.home.catalog"
        catalog.alwaysBounceVertical = true
        catalog.isDirectionalLockEnabled = true
        catalog.showsHorizontalScrollIndicator = false
        catalog.indicatorStyle = .white
        catalog.contentInsetAdjustmentBehavior = .never
        content.axis = .vertical
        content.spacing = 9
        content.translatesAutoresizingMaskIntoConstraints = false
        catalog.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: catalog.contentLayoutGuide.leadingAnchor, constant: 2),
            content.trailingAnchor.constraint(equalTo: catalog.contentLayoutGuide.trailingAnchor, constant: -2),
            content.topAnchor.constraint(equalTo: catalog.contentLayoutGuide.topAnchor, constant: 2),
            content.bottomAnchor.constraint(equalTo: catalog.contentLayoutGuide.bottomAnchor, constant: -14),
            content.widthAnchor.constraint(equalTo: catalog.frameLayoutGuide.widthAnchor, constant: -4)
        ])

        let google = actionButton("Google", symbol: "magnifyingglass", id: "shortcut.google") {
            open(ShortcutSection.google.url)
        }
        google.configuration?.image = CarShortcutArtwork.image(for: ShortcutSection.google, size: 20)
        let services = UIStackView(arrangedSubviews: [google])
        if let channels {
            services.addArrangedSubview(actionButton("TV / IPTV", symbol: "play.tv.fill", id: "iptv", action: channels))
        }
        if let playLink {
            services.addArrangedSubview(actionButton(String(localized: "Bağlantı oynat"), symbol: "link", id: "playLink", action: playLink))
        }
        services.spacing = 6
        services.distribution = .fillEqually
        services.heightAnchor.constraint(equalToConstant: 44).isActive = true
        content.addArrangedSubview(services)

        // The phone and the dashboard share one catalog, including custom sections.
        for (index, section) in ShortcutSection.directory.enumerated() where !section.sites.isEmpty {
            let identifier: String
            let symbol: String
            switch section.title {
            case "Video ve Müzik": (identifier, symbol) = ("video", "play.rectangle.fill")
            case "Canlı Yayın ve Spor": (identifier, symbol) = ("live", "antenna.radiowaves.left.and.right")
            case "Sosyal ve Müzik": (identifier, symbol) = ("social", "person.2.fill")
            default: (identifier, symbol) = ("custom.\(index)", "globe")
            }
            let heading = sectionHeading(NSLocalizedString(section.title, comment: "Site category"),
                                         symbol: symbol, identifier: identifier)
            let grid = UIStackView()
            grid.axis = .vertical
            grid.spacing = 6
            let group = UIStackView(arrangedSubviews: [heading, grid])
            group.axis = .vertical
            group.spacing = 5
            content.addArrangedSubview(group)
            grids.append((section, grid))
        }

        let layout = UIStackView(arrangedSubviews: [header, catalog])
        layout.axis = .vertical
        layout.spacing = 5
        layout.translatesAutoresizingMaskIntoConstraints = false
        addSubview(layout)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            layout.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            layout.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            layout.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = bounds
        CATransaction.commit()
        // Leave at least 84 points for each tile, including on compact head units.
        let available = max(0, bounds.width - 20)
        let count = max(1, min(8, Int((available + 6) / 90)))
        guard bounds.width > 0, count != columns else { return }
        columns = count
        for (section, grid) in grids {
            grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
            // Fill short sections. Align the last partial row with the one above it.
            let rowCount = min(columns, section.sites.count)
            guard rowCount > 0 else { continue }
            for first in stride(from: 0, to: section.sites.count, by: rowCount) {
                let line = UIStackView()
                line.distribution = .fillEqually
                line.spacing = 6
                for position in 0..<rowCount {
                    let index = first + position
                    if index < section.sites.count {
                        let site = section.sites[index]
                        let tile = CarBrowserSiteButton(site: site)
                        tile.addAction(UIAction { [weak self] _ in self?.open(site.url) }, for: .touchUpInside)
                        line.addArrangedSubview(tile)
                    } else {
                        line.addArrangedSubview(UIView())
                    }
                }
                line.heightAnchor.constraint(equalToConstant: 58).isActive = true
                grid.addArrangedSubview(line)
            }
        }
    }

    private func utilityButton(_ title: String, symbol: String, id: String,
                               action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)),
                        for: .normal)
        button.tintColor = .white
        button.backgroundColor = CarDashboardPalette.surface
        button.layer.cornerRadius = 11
        button.layer.cornerCurve = .continuous
        button.accessibilityIdentifier = "carWindow." + id
        button.accessibilityLabel = title
        button.widthAnchor.constraint(equalToConstant: 36).isActive = true
        button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func actionButton(_ title: String, symbol: String, id: String,
                              action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.image = UIImage(systemName: symbol)?.withTintColor(CarDashboardPalette.accent,
                                                                renderingMode: .alwaysOriginal)
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 3, bottom: 3, trailing: 3)
        config.titleLineBreakMode = .byTruncatingTail
        config.baseBackgroundColor = CarDashboardPalette.surface
        config.baseForegroundColor = .white
        config.cornerStyle = .large
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var output = input
            output.font = .systemFont(ofSize: 13, weight: .semibold)
            return output
        }
        let button = UIButton(configuration: config)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.78
        button.accessibilityIdentifier = "carWindow." + id
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func searchButton(action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = "carWindow.address"
        button.accessibilityLabel = String(localized: "Google’da ara veya adres gir")
        button.backgroundColor = CarDashboardPalette.surface
        button.layer.cornerRadius = 12
        button.layer.cornerCurve = .continuous
        button.layer.borderColor = CarDashboardPalette.accent.withAlphaComponent(0.34).cgColor
        button.layer.borderWidth = 0.5
        let icon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
        icon.tintColor = CarDashboardPalette.accent
        icon.contentMode = .scaleAspectFit
        let hint = UILabel()
        hint.text = String(localized: "Google’da ara veya adres gir")
        hint.textColor = .white
        hint.font = .systemFont(ofSize: 14)
        hint.lineBreakMode = .byTruncatingTail
        let keyboard = UIImageView(image: UIImage(systemName: "keyboard"))
        keyboard.tintColor = CarDashboardPalette.muted
        keyboard.contentMode = .scaleAspectFit
        for child in [icon, hint, keyboard] {
            child.translatesAutoresizingMaskIntoConstraints = false
            child.isUserInteractionEnabled = false
            child.isAccessibilityElement = false
            button.addSubview(child)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18), icon.heightAnchor.constraint(equalToConstant: 18),
            hint.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            hint.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            hint.trailingAnchor.constraint(equalTo: keyboard.leadingAnchor, constant: -10),
            keyboard.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -14),
            keyboard.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            keyboard.widthAnchor.constraint(equalToConstant: 20), keyboard.heightAnchor.constraint(equalToConstant: 20)
        ])
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    private func sectionHeading(_ title: String, symbol: String, identifier: String) -> UIStackView {
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = CarDashboardPalette.accent
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        let label = UILabel()
        label.text = title
        label.textColor = .white
        label.font = .systemFont(ofSize: 14, weight: .bold)
        label.accessibilityIdentifier = "carWindow.section." + identifier
        label.accessibilityTraits.insert(.header)
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.spacing = 7
        stack.heightAnchor.constraint(equalToConstant: 21).isActive = true
        return stack
    }
}

@MainActor
private final class CarBrowserSiteButton: UIButton {
    init(site: BrowserShortcut) {
        super.init(frame: .zero)
        accessibilityIdentifier = "carWindow.shortcut." + site.id
        accessibilityLabel = site.name
        accessibilityHint = site.url.host
        backgroundColor = CarDashboardPalette.surface
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.borderColor = CarDashboardPalette.stroke.cgColor
        layer.borderWidth = 0.5
        let image = UIImageView(image: CarShortcutArtwork.image(for: site, size: 30))
        image.contentMode = .scaleAspectFit
        image.layer.cornerRadius = 8
        image.layer.cornerCurve = .continuous
        image.clipsToBounds = true
        let title = UILabel()
        title.text = site.name
        title.textColor = .white
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textAlignment = .center
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.8
        title.lineBreakMode = .byTruncatingTail
        for child in [image, title] {
            child.translatesAutoresizingMaskIntoConstraints = false
            child.isUserInteractionEnabled = false
            child.isAccessibilityElement = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: 30), image.heightAnchor.constraint(equalToConstant: 30),
            image.centerXAnchor.constraint(equalTo: centerXAnchor), image.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            title.topAnchor.constraint(equalTo: image.bottomAnchor, constant: 3),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            title.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? CarDashboardPalette.accent.withAlphaComponent(0.2) : CarDashboardPalette.surface
            layer.borderColor = (isHighlighted ? CarDashboardPalette.accent : CarDashboardPalette.stroke).cgColor
        }
    }
}
