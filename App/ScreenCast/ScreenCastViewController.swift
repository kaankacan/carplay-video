import Combine
import UIKit

extension CastCameraSide {
    init?(_ orientation: UIDeviceOrientation) {
        switch orientation {
        case .landscapeLeft: self = .left
        case .landscapeRight: self = .right
        default: return nil
        }
    }
}

@MainActor
final class ScreenCastViewController: UIViewController {
    var onFullscreenChange: ((Bool) -> Void)?
    private let onClose: (() -> Void)?
    private let session = ScreenCastSession.shared
    private let imageView = UIImageView()
    private let instructions = UILabel()
    private let status = UILabel()
    private let waiting = UIStackView()
    private let stopButton = UIButton(type: .system)
    private let fullscreenButton = UIButton(type: .system)
    private var observers = Set<AnyCancellable>()
    private var presentation = CastPresentation()
    private let sizeButton = UIButton(type: .system)
    private let rotateButton = UIButton(type: .system)
    private let halfTurnButton = UIButton(type: .system)
    private let automaticButton = UIButton(type: .system)
    private let controls = UIStackView()
    private var hideTask: Task<Void, Never>?

    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func willMove(toParent parent: UIViewController?) {
        if parent == nil, self.parent != nil {
            hideTask?.cancel()
            session.stop()
            resetDisplay()
        }
        super.willMove(toParent: parent)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.clipsToBounds = true
        imageView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleControls)))
        imageView.accessibilityIdentifier = "cast.car.screen"
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = String(localized: "Paylaşılan iPhone ekranı")
        // Layout is computed in unrotated coordinates. The host clips only
        // confirmed pillarboxing when the user has chosen to fill the screen.
        view.clipsToBounds = true
        view.addSubview(imageView)

        instructions.text = String(localized: "iPhone’da CarPlayVideo → Yayınla → Ekranı paylaş yolunu izle.\nPaylaşım isteğini iPhone’da onayla.")
        instructions.font = .systemFont(ofSize: 14)
        instructions.textColor = CarDashboardPalette.muted
        instructions.numberOfLines = 0
        instructions.textAlignment = .center
        instructions.translatesAutoresizingMaskIntoConstraints = false
        instructions.accessibilityIdentifier = "cast.car.instructions"
        status.font = .systemFont(ofSize: 18, weight: .semibold)
        status.textColor = .white
        status.numberOfLines = 2
        status.textAlignment = .center
        status.translatesAutoresizingMaskIntoConstraints = false
        status.accessibilityIdentifier = "cast.car.status"
        let symbol = UIImageView(image: UIImage(named: "CarPlayVideoMark"))
        symbol.clipsToBounds = true
        symbol.layer.cornerRadius = 10
        symbol.layer.cornerCurve = .continuous
        symbol.heightAnchor.constraint(equalToConstant: 40).isActive = true
        symbol.widthAnchor.constraint(equalToConstant: 40).isActive = true
        symbol.preferredSymbolConfiguration = .init(pointSize: 30, weight: .medium)
        symbol.contentMode = .scaleAspectFit
        symbol.tintColor = CarDashboardPalette.accent
        waiting.axis = .vertical
        waiting.spacing = 9
        waiting.alignment = .center
        waiting.translatesAutoresizingMaskIntoConstraints = false
        [symbol, status, instructions].forEach { waiting.addArrangedSubview($0) }
        view.addSubview(waiting)

        var stop = UIButton.Configuration.filled()
        stop.image = UIImage(systemName: "stop.fill")
        stop.baseBackgroundColor = CarDashboardPalette.surface.withAlphaComponent(0.94)
        stop.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .semibold)
        stop.contentInsets = .zero
        stop.baseForegroundColor = .white
        stop.cornerStyle = .capsule
        stopButton.configuration = stop
        stopButton.configuration?.baseForegroundColor = .systemRed
        stopButton.accessibilityLabel = String(localized: "Ekran paylaşımını durdur")
        stopButton.accessibilityIdentifier = "cast.car.stop"
        stopButton.addAction(UIAction { [weak self] _ in
            self?.session.stop()
            self?.resetDisplay()
        }, for: .touchUpInside)

        fullscreenButton.configuration = stop
        fullscreenButton.accessibilityIdentifier = "cast.car.fullscreen"
        fullscreenButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.presentation.toggleFullscreen()
            self.applyDisplay()
        }, for: .touchUpInside)
        sizeButton.configuration = stop
        sizeButton.accessibilityIdentifier = "cast.car.sizing"
        sizeButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.presentation.toggleSizing()
            self.applyDisplay()
        }, for: .touchUpInside)

        var halfTurn = stop
        halfTurn.image = nil
        halfTurn.title = "180°"
        halfTurn.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var label = attributes
            label.font = .systemFont(ofSize: 14, weight: .semibold)
            return label
        }
        halfTurnButton.configuration = halfTurn
        halfTurnButton.accessibilityIdentifier = "cast.car.halfTurn"
        halfTurnButton.accessibilityLabel = String(localized: "Görüntüyü 180° döndür")
        halfTurnButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.presentation.rotateHalfTurn()
            self.applyDisplay()
        }, for: .touchUpInside)

        rotateButton.configuration = stop
        rotateButton.configuration?.image = UIImage(systemName: "rotate.left")
        rotateButton.accessibilityIdentifier = "cast.car.rotate"
        rotateButton.accessibilityLabel = String(localized: "Görüntüyü sola döndür")
        rotateButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.presentation.rotateLeft()
            self.applyDisplay()
        }, for: .touchUpInside)
        automaticButton.configuration = stop
        automaticButton.configuration?.image = UIImage(systemName: "arrow.triangle.2.circlepath")
        automaticButton.accessibilityIdentifier = "cast.car.automatic"
        automaticButton.accessibilityLabel = String(localized: "Otomatik yöne dön")
        automaticButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.presentation.resetOrientation()
            self.applyDisplay()
        }, for: .touchUpInside)

        let close = UIButton(type: .system)
        close.configuration = stop
        close.configuration?.image = UIImage(systemName: "chevron.left")
        close.accessibilityLabel = String(localized: "Ana sayfaya dön")
        close.accessibilityIdentifier = "cast.car.close"
        close.isHidden = onClose == nil
        close.addAction(UIAction { [weak self] _ in
            self?.session.stop()
            self?.resetDisplay()
            self?.onClose?()
        }, for: .touchUpInside)

        let buttons = [close, halfTurnButton, rotateButton, automaticButton, sizeButton, fullscreenButton, stopButton]
        buttons.forEach { controls.addArrangedSubview($0) }
        controls.axis = .horizontal
        controls.spacing = 4
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        let center = waiting.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 8)
        center.priority = .defaultHigh
        for button in buttons {
            let width = button.widthAnchor.constraint(equalToConstant: button === halfTurnButton ? 52 : 40)
            width.priority = .init(999)
            width.isActive = true
            button.heightAnchor.constraint(equalToConstant: 40).isActive = true
        }
        NSLayoutConstraint.activate([
            waiting.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            waiting.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            center,
            waiting.topAnchor.constraint(greaterThanOrEqualTo: controls.bottomAnchor, constant: 3),
            status.widthAnchor.constraint(equalTo: waiting.widthAnchor),
            instructions.widthAnchor.constraint(equalTo: waiting.widthAnchor),
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 5),
            controls.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -5),
            controls.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 5)
        ])
        // A camera-side hint can arrive after the first frame or while the
        // stream is idle. Only a settled landscape event can change the angle.
        NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateOrientation(UIDevice.current.orientation)
            }.store(in: &observers)
        session.images.sink { [weak self] frame in
            self?.display(frame)
        }.store(in: &observers)
        session.$phase.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }.store(in: &observers)
        refresh()
    }

    func updateOrientation(_ orientation: UIDeviceOrientation) {
        guard imageView.image != nil, let side = CastCameraSide(orientation) else { return }
        let previous = presentation.leftTurns
        presentation.updateCameraSide(side)
        if presentation.leftTurns != previous { layoutImage() }
    }

    func display(_ frame: ScreenCastFrame?) {
        let firstVisible = imageView.image == nil
        imageView.image = frame?.image
        guard let frame else {
            // A temporary system pause clears the pixels, but the same cast
            // must resume with the user's chosen angle and sizing.
            resetDisplay(preservingChoices: session.phase == .paused)
            refresh()
            return
        }
        let previous = presentation
        if firstVisible {
            presentation.updateCameraSide(CastCameraSide(UIDevice.current.orientation))
        }
        let size = frame.image.size
        presentation.receive(width: size.width, height: size.height, hasMovieBars: frame.hasMovieBars)
        if firstVisible || previous != presentation {
            applyDisplay()
            refresh()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutImage()
    }

    private func layoutImage() {
        imageView.bounds = CGRect(origin: .zero, size: presentation.imageBounds(in: view.bounds.size))
        imageView.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        imageView.transform = CGAffineTransform(rotationAngle: -CGFloat(presentation.leftTurns) * .pi / 2)
    }

    private func resetDisplay(preservingChoices: Bool = false) {
        hideTask?.cancel()
        if presentation.fullscreen { onFullscreenChange?(false) }
        if !preservingChoices { presentation = CastPresentation() }
        controls.isHidden = false
    }

    private func applyDisplay() {
        imageView.contentMode = presentation.stretch ? .scaleToFill : .scaleAspectFit
        layoutImage()
        automaticButton.isHidden = !presentation.isManual
        sizeButton.isHidden = !presentation.fullscreen || !presentation.isLandscape
        sizeButton.configuration?.image = UIImage(systemName: presentation.stretch ? "aspectratio" : "arrow.left.and.right")
        sizeButton.accessibilityLabel = presentation.stretch ? String(localized: "Orijinal orana dön") : String(localized: "Ekranı doldur")
        fullscreenButton.configuration?.image = UIImage(systemName: presentation.fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        fullscreenButton.accessibilityLabel = presentation.fullscreen ? String(localized: "Normal görünüme dön") : String(localized: "Tam ekran")
        onFullscreenChange?(presentation.fullscreen)
        revealControls()
    }

    @objc private func toggleControls() {
        if controls.isHidden { revealControls() }
        else if presentation.fullscreen && !UIAccessibility.isVoiceOverRunning { controls.isHidden = true }
    }

    private func revealControls() {
        hideTask?.cancel()
        controls.isHidden = false
        guard presentation.fullscreen, !UIAccessibility.isVoiceOverRunning else { return }
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.presentation.fullscreen, !UIAccessibility.isVoiceOverRunning else { return }
            self.controls.isHidden = true
        }
    }

    private func refresh() {
        let hasImage = imageView.image != nil
        view.backgroundColor = hasImage ? .black : CarDashboardPalette.ink
        waiting.isHidden = hasImage
        imageView.isAccessibilityElement = hasImage
        status.text = session.statusText
        instructions.isHidden = session.phase == .unavailable
        stopButton.isHidden = !session.phase.isRunning && session.phase != .choosing
        fullscreenButton.isHidden = !hasImage
        rotateButton.isHidden = !hasImage
        halfTurnButton.isHidden = !hasImage
        automaticButton.isHidden = !hasImage || !presentation.isManual
        sizeButton.isHidden = !hasImage || !presentation.fullscreen || !presentation.isLandscape
    }
}
