import UIKit

@MainActor
final class CarStartView: UIView {
    private let backdrop = CAGradientLayer()
    private let choices = UIStackView()
    private let heading = UILabel()
    private let content = UIStackView()
    private lazy var buttonHeight = choices.heightAnchor.constraint(equalToConstant: 54)
    private var compactLayout: Bool?

    convenience init(parked: @escaping () -> Void, audioOnly: @escaping () -> Void) {
        self.init(title: String(localized: "Araç park hâlinde mi?"), symbol: nil)
        addChoice(String(localized: "Evet, park halindeyim"), symbol: "parkingsign.circle.fill", id: "parked",
                  primary: true, action: parked)
        addChoice(String(localized: "Hayır, yalnızca ses"), symbol: "waveform", id: "notParked", action: audioOnly)
    }

    convenience init(playLink: @escaping () -> Void, channels: @escaping () -> Void,
                     changeMode: @escaping () -> Void) {
        self.init(title: String(localized: "Yalnızca ses"), symbol: "speaker.wave.2.fill")
        addChoice(String(localized: "Bağlantıdan oynat"), symbol: "link", id: "playLink", action: playLink)
        addChoice(String(localized: "TV / IPTV sesi"), symbol: "radio.fill", id: "iptv", action: channels)
        let change = CarWindowButton.make(String(localized: "Modu değiştir"), "mode", action: changeMode)
        change.backgroundColor = .clear
        change.tintColor = CarDashboardPalette.accent
        change.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        change.heightAnchor.constraint(equalToConstant: 36).isActive = true
        content.addArrangedSubview(change)
    }

    private init(title: String, symbol: String?) {
        super.init(frame: .zero)
        accessibilityIdentifier = "carWindow.start"
        backdrop.type = .radial
        backdrop.startPoint = CGPoint(x: 0.5, y: 0)
        backdrop.endPoint = CGPoint(x: 1.12, y: 1.2)
        backdrop.colors = [UIColor(red: 0.045, green: 0.18, blue: 0.15, alpha: 1).cgColor,
                           CarDashboardPalette.ink.cgColor]
        layer.addSublayer(backdrop)

        let icon = UIImageView(image: symbol.flatMap { UIImage(systemName: $0) } ?? UIImage(named: "CarPlayVideoMark"))
        icon.accessibilityIdentifier = "carWindow.brand"
        icon.clipsToBounds = true
        icon.layer.cornerRadius = 7
        icon.layer.cornerCurve = .continuous
        icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 28).isActive = true
        icon.tintColor = CarDashboardPalette.accent
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        icon.contentMode = .scaleAspectFit
        let brand = UILabel()
        brand.text = "CarPlayVideo"
        brand.textColor = CarDashboardPalette.accent
        brand.font = .systemFont(ofSize: 16, weight: .bold)
        let identity = UIStackView(arrangedSubviews: [icon, brand])
        identity.alignment = .center
        identity.spacing = 7
        heading.text = title
        heading.textColor = .white
        heading.accessibilityTraits.insert(.header)
        heading.textAlignment = .center
        heading.adjustsFontSizeToFitWidth = true
        heading.minimumScaleFactor = 0.72

        choices.distribution = .fillEqually
        choices.spacing = 10
        content.axis = .vertical
        content.alignment = .center
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        [identity, heading, choices].forEach { content.addArrangedSubview($0) }
        let fill = content.widthAnchor.constraint(equalTo: widthAnchor, constant: -32)
        fill.priority = .defaultHigh
        buttonHeight.priority = .init(999)
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            content.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            fill, buttonHeight,
            heading.widthAnchor.constraint(equalTo: content.widthAnchor),
            choices.widthAnchor.constraint(equalTo: content.widthAnchor)
        ])
        updateMetrics(compact: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        let compact = bounds.height < 300
        if compactLayout != compact { updateMetrics(compact: compact) }
        super.layoutSubviews()
        backdrop.frame = bounds
    }

    private func updateMetrics(compact: Bool) {
        compactLayout = compact
        heading.font = .systemFont(ofSize: compact ? 22 : 29, weight: .bold)
        content.spacing = compact ? 10 : 17
        buttonHeight.constant = compact ? 54 : 72
    }

    private func addChoice(_ title: String, symbol: String, id: String,
                           primary: Bool = false, action: @escaping () -> Void) {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.image = UIImage(systemName: symbol)
        config.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .semibold)
        config.imagePadding = 8
        config.contentInsets = .init(top: 6, leading: 8, bottom: 6, trailing: 8)
        config.background.cornerRadius = 16
        config.cornerStyle = .fixed
        config.baseBackgroundColor = primary ? CarDashboardPalette.accent : CarDashboardPalette.surface
        config.baseForegroundColor = primary ? CarDashboardPalette.ink : .white
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = .systemFont(ofSize: 15, weight: .semibold)
            return result
        }
        let button = UIButton(configuration: config)
        button.accessibilityIdentifier = "carWindow." + id
        button.accessibilityLabel = title
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.72
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        choices.addArrangedSubview(button)
    }
}
