import UIKit

@MainActor
enum CarVideoBackButton {
    // Keep the picture clear while making the whole corner tappable.
    static func install(in host: UIView, label: String, id: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .custom)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        let disc = UIImageView(image: UIImage(systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)))
        disc.contentMode = .center
        disc.tintColor = .white
        disc.backgroundColor = .black.withAlphaComponent(0.62)
        disc.layer.cornerRadius = 12
        disc.layer.borderWidth = 0.6
        disc.layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor
        disc.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(disc)
        button.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(button)
        let guide = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: guide.topAnchor),
            button.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44),
            disc.widthAnchor.constraint(equalToConstant: 24),
            disc.heightAnchor.constraint(equalToConstant: 24),
            disc.topAnchor.constraint(equalTo: button.topAnchor, constant: 7),
            disc.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -8)
        ])
        return button
    }
}
