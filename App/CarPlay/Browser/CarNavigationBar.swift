import Combine
import UIKit

@MainActor
enum CarDashboardPalette {
    static let accent = UIColor(red: 0.21, green: 0.89, blue: 0.59, alpha: 1)
    static let ink = UIColor(red: 0.04, green: 0.06, blue: 0.07, alpha: 1)
    static let surface = UIColor(red: 0.095, green: 0.115, blue: 0.13, alpha: 1)
    static let muted = UIColor(red: 0.75, green: 0.79, blue: 0.81, alpha: 1)
    static let stroke = UIColor.white.withAlphaComponent(0.095)
}

enum CarDestination: String, CaseIterable {
    case home, favorites, cast, browser

    var title: String {
        switch self {
        case .home: return String(localized: "Ana Sayfa")
        case .favorites: return String(localized: "Favoriler")
        case .cast: return String(localized: "Yayınla")
        case .browser: return String(localized: "Tarayıcı")
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .favorites: return "star.fill"
        case .cast: return "airplayvideo"
        case .browser: return "safari.fill"
        }
    }
}

@MainActor
final class CarNavigationBar: UIStackView {
    init(selected: CarDestination, select: @escaping (CarDestination) -> Void) {
        super.init(frame: .zero)
        accessibilityIdentifier = "carWindow.navigation"
        spacing = 4
        distribution = .fillEqually
        for destination in CarDestination.allCases {
            let active = destination == selected
            var configuration = UIButton.Configuration.filled()
            configuration.title = destination.title
            configuration.image = UIImage(systemName: destination.symbol)
            configuration.imagePadding = 6
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            configuration.baseBackgroundColor = active ? CarDashboardPalette.accent : CarDashboardPalette.surface
            configuration.baseForegroundColor = active ? CarDashboardPalette.ink : .white
            configuration.cornerStyle = .capsule
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 3, bottom: 2, trailing: 3)
            configuration.titleLineBreakMode = .byTruncatingTail
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var result = attributes
                result.font = .systemFont(ofSize: 11.5, weight: active ? .bold : .semibold)
                return result
            }
            let button = UIButton(configuration: configuration)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.8
            button.accessibilityIdentifier = "carWindow.tab." + destination.rawValue
            button.accessibilityLabel = destination.title
            if active { button.accessibilityTraits.insert(.selected) }
            button.addAction(UIAction { _ in select(destination) }, for: .touchUpInside)
            addArrangedSubview(button)
        }
        let height = heightAnchor.constraint(equalToConstant: 26)
        height.priority = .init(999)
        height.isActive = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }
}

@MainActor
final class CarFavoritesView: UIView {
    private let stack = UIStackView()
    private let favorites: BrowserFavorites
    private let open: (URL) -> Void
    private var changes: AnyCancellable?

    init(favorites: BrowserFavorites = .shared, open: @escaping (URL) -> Void,
         channels: @escaping () -> Void) {
        self.favorites = favorites
        self.open = open
        super.init(frame: .zero)
        accessibilityIdentifier = "carWindow.favorites"
        backgroundColor = CarDashboardPalette.ink
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        stack.axis = .vertical
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        var config = UIButton.Configuration.filled()
        config.title = String(localized: "Favori TV kanalları")
        config.image = UIImage(systemName: "play.tv.fill")
        config.imagePadding = 9
        config.baseForegroundColor = CarDashboardPalette.accent
        config.baseBackgroundColor = CarDashboardPalette.accent.withAlphaComponent(0.11)
        config.cornerStyle = .large
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
            var output = input
            output.font = .systemFont(ofSize: 14, weight: .semibold)
            return output
        }
        let channelButton = UIButton(configuration: config)
        channelButton.accessibilityIdentifier = "carWindow.favoriteChannels"
        channelButton.addAction(UIAction { _ in channels() }, for: .touchUpInside)
        channelButton.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let layout = UIStackView(arrangedSubviews: [channelButton, scroll])
        layout.axis = .vertical
        layout.spacing = 8
        layout.translatesAutoresizingMaskIntoConstraints = false
        addSubview(layout)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            layout.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            layout.topAnchor.constraint(equalTo: topAnchor, constant: 6), layout.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        changes = favorites.$entries.receive(on: RunLoop.main).sink { [weak self] _ in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func reload() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if favorites.entries.isEmpty {
            let star = UIImageView(image: UIImage(systemName: "star"))
            star.contentMode = .center
            star.tintColor = CarDashboardPalette.muted
            star.heightAnchor.constraint(equalToConstant: 36).isActive = true
            stack.addArrangedSubview(star)
            let empty = UILabel()
            empty.text = String(localized: "Site eklemek için tarayıcıdaki yıldıza dokun.")
            empty.textColor = CarDashboardPalette.muted
            empty.numberOfLines = 0
            empty.textAlignment = .center
            empty.font = .systemFont(ofSize: 14)
            stack.addArrangedSubview(empty)
        }
        let sites = [ShortcutSection.google] + ShortcutSection.directory.flatMap(\.sites)
        for entry in favorites.entries {
            var configuration = UIButton.Configuration.filled()
            configuration.title = entry.title
            configuration.titleLineBreakMode = .byTruncatingTail
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
                var output = input
                output.font = .systemFont(ofSize: 14, weight: .semibold)
                return output
            }
            if let host = entry.url.host, host != entry.title {
                configuration.subtitle = host
                configuration.subtitleLineBreakMode = .byTruncatingTail
                let muted = CarDashboardPalette.muted
                configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { input in
                    var output = input
                    output.foregroundColor = muted
                    output.font = .systemFont(ofSize: 11)
                    return output
                }
            }
            if let site = sites.first(where: { $0.url.host == entry.url.host }) {
                configuration.image = CarShortcutArtwork.image(for: site, size: 28)
            } else {
                configuration.image = UIImage(systemName: "globe")
            }
            configuration.imagePadding = 10
            configuration.baseBackgroundColor = CarDashboardPalette.surface
            configuration.baseForegroundColor = .white
            configuration.cornerStyle = .large
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
            let button = UIButton(configuration: configuration)
            button.contentHorizontalAlignment = .leading
            button.accessibilityIdentifier = "carWindow.favorite." + entry.id.uuidString
            button.addAction(UIAction { [weak self] _ in self?.open(entry.url) }, for: .touchUpInside)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            stack.addArrangedSubview(button)
        }
    }
}
