import UIKit
import WebKit

@MainActor
enum CarWindowButton {
    static func make(_ title: String, _ id: String, systemImage: String? = nil,
                     action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        if let systemImage { button.setImage(UIImage(systemName: systemImage), for: .normal) }
        else { button.setTitle(title, for: .normal) }
        button.accessibilityLabel = title
        button.accessibilityIdentifier = "carWindow." + id
        button.backgroundColor = CarDashboardPalette.surface
        button.tintColor = .white
        button.layer.cornerCurve = .continuous
        button.layer.cornerRadius = 7
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }
}

@MainActor
final class CarBrowserPageView: UIStackView {
    struct Actions {
        let back: () -> Void
        let home: () -> Void
        let address: () -> Void
        let favorite: () -> Void
        let search: () -> Void
        let fillVideo: () -> Void
        let changeMode: () -> Void
        let retry: () -> Void
    }

    private let toolbar = UIStackView()
    private let webContainer = UIView()
    private let status = UIStackView()
    private let message = UILabel()
    private let address: UIButton
    private let search: UIButton
    private let favorite: UIButton

    var pageDescription: String? { address.accessibilityValue }

    init(actions: Actions) {
        address = CarWindowButton.make(String(localized: "Adres gir"), "address", action: actions.address)
        search = CarWindowButton.make(String(localized: "Ara"), "search", systemImage: "magnifyingglass", action: actions.search)
        favorite = CarWindowButton.make(String(localized: "Favoriye ekle"), "favorite", systemImage: "star", action: actions.favorite)
        super.init(frame: .zero)
        axis = .vertical
        spacing = 2

        let back = CarWindowButton.make(String(localized: "Geri"), "back", systemImage: "chevron.backward", action: actions.back)
        let home = CarWindowButton.make(String(localized: "Site kısayolları"), "home", systemImage: "house", action: actions.home)
        let fill = CarWindowButton.make(String(localized: "Ekranı doldur"), "fillVideo",
                                        systemImage: "arrow.up.left.and.arrow.down.right", action: actions.fillVideo)
        let mode = CarWindowButton.make(String(localized: "Modu değiştir"), "mode", systemImage: "car.fill", action: actions.changeMode)
        for control in [back, home, address, favorite, search, fill, mode] { toolbar.addArrangedSubview(control) }
        toolbar.accessibilityIdentifier = "carWindow.toolbar"
        toolbar.spacing = 4
        for control in [back, home, favorite, search, fill, mode] {
            control.widthAnchor.constraint(equalToConstant: 32).isActive = true
            control.layer.cornerRadius = 12
            control.setPreferredSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 14, weight: .medium), forImageIn: .normal)
        }
        search.tintColor = CarDashboardPalette.accent
        address.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        address.layer.cornerRadius = 12
        address.layer.borderWidth = 0.5
        address.layer.borderColor = CarDashboardPalette.stroke.cgColor
        address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let toolbarHeight = toolbar.heightAnchor.constraint(equalToConstant: 26)
        toolbarHeight.priority = .init(999)
        toolbarHeight.isActive = true

        message.font = .systemFont(ofSize: 13, weight: .medium)
        message.textColor = CarDashboardPalette.muted
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        message.numberOfLines = 2
        status.spacing = 4
        status.addArrangedSubview(message)
        let retry = CarWindowButton.make(String(localized: "Yeniden yükle"), "retry", systemImage: "arrow.clockwise", action: actions.retry)
        retry.tintColor = CarDashboardPalette.accent
        retry.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let retryHeight = retry.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        retryHeight.priority = .defaultHigh
        retryHeight.isActive = true
        status.addArrangedSubview(retry)

        addArrangedSubview(toolbar)
        addArrangedSubview(webContainer)
        addArrangedSubview(status)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func update(_ tab: BrowserTab, favorite isFavorite: Bool, stretched: Bool, error: String?,
                playbackStalled: Bool = false) {
        attach(tab.webView)
        address.setTitle(tab.isLoading ? String(localized: "Yükleniyor…") : tab.displayHost, for: .normal)
        address.accessibilityValue = [tab.title, tab.url?.absoluteString].compactMap { $0 }.joined(separator: " · ")
        search.accessibilityLabel = CarYouTubeSearchBridge.isYouTubePage(tab.url) ? String(localized: "YouTube’da ara") : String(localized: "Google’da ara")
        favorite.setImage(UIImage(systemName: isFavorite ? "star.fill" : "star"), for: .normal)
        favorite.tintColor = isFavorite ? CarDashboardPalette.accent : .white
        favorite.accessibilityLabel = isFavorite ? String(localized: "Favorilerden kaldır") : String(localized: "Favoriye ekle")
        toolbar.isHidden = stretched
        status.isHidden = !playbackStalled && (stretched || error == nil)
        message.text = playbackStalled
            ? String(localized: "Tarayıcıda video ilerlemedi") + " · " + String(localized: "Yeniden dene")
            : error
    }

    private func attach(_ web: WKWebView) {
        // WebKit temporarily reparents this view to present its fullscreen player.
        guard web.superview !== webContainer, web.fullscreenState == .notInFullscreen else { return }
        webContainer.subviews.forEach { $0.removeFromSuperview() }
        web.accessibilityIdentifier = "carWindow.web"
        web.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            web.topAnchor.constraint(equalTo: webContainer.topAnchor),
            web.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor)
        ])
    }
}
