import UIKit

/// One geometry record per section. There is no array of layout attributes for
/// the entire playlist, even on a cold open or after a change of display size.
@MainActor
final class IPTVGrid: UICollectionViewLayout {
    enum Section: Equatable { case recent, groups, channels }

    static func columns(for width: CGFloat, section: Section) -> Int {
        let minimum: CGFloat = section == .groups ? 126 : 103
        let cap = section == .groups ? 5 : 7
        return max(1, min(cap, Int((max(0, width) + 6) / minimum)))
    }

    private struct Band {
        let top: CGFloat
        let columns: Int
        let count: Int
        let height: CGFloat
        let width: CGFloat
        var rows: Int { (count + columns - 1) / columns }
        var stride: CGFloat { height + 6 }
        var start: CGFloat { top + 26 }
        var bottom: CGFloat { start + CGFloat(rows) * stride }

        func frame(_ item: Int) -> CGRect {
            let column = item % columns
            let step = (width + 6) / CGFloat(columns)
            let x = floor(CGFloat(column) * step)
            let edge = floor(CGFloat(column + 1) * step) - 6
            return CGRect(x: x, y: start + CGFloat(item / columns) * stride,
                          width: max(1, edge - x), height: height)
        }
    }

    private var bands: [Band] = []
    private var size = CGSize.zero
    var section: ((Int) -> Section?)?

    override func prepare() {
        super.prepare()
        guard let grid = collectionView else { return }
        let width = max(1, floor(grid.bounds.width))
        bands.removeAll(keepingCapacity: true)
        var top: CGFloat = 0
        for index in 0..<grid.numberOfSections {
            let kind = section?(index) ?? .channels
            let band = Band(top: top, columns: Self.columns(for: width, section: kind),
                            count: grid.numberOfItems(inSection: index),
                            height: kind == .groups ? 46 : 76, width: width)
            bands.append(band)
            top = band.bottom
        }
        size = CGSize(width: width, height: top)
    }

    override var collectionViewContentSize: CGSize { size }
    override func shouldInvalidateLayout(forBoundsChange bounds: CGRect) -> Bool {
        collectionView?.bounds.width != bounds.width
    }

    override func layoutAttributesForItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard bands.indices.contains(path.section),
              (0..<bands[path.section].count).contains(path.item) else { return nil }
        let item = UICollectionViewLayoutAttributes(forCellWith: path)
        item.frame = bands[path.section].frame(path.item)
        return item
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard kind == UICollectionView.elementKindSectionHeader, bands.indices.contains(path.section) else { return nil }
        let band = bands[path.section]
        let header = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: kind, with: path)
        header.frame = CGRect(x: 0, y: band.top, width: band.width, height: 26)
        return header
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var result = [UICollectionViewLayoutAttributes]()
        for (index, band) in bands.enumerated() where rect.maxY > band.top && rect.minY < band.bottom {
            if rect.minY < band.start,
               let header = layoutAttributesForSupplementaryView(ofKind: UICollectionView.elementKindSectionHeader,
                                                                  at: IndexPath(item: 0, section: index)) {
                result.append(header)
            }
            let first = Int(max(0, min(band.bottom, rect.minY) - band.start) / band.stride)
            let last = Int(ceil(max(0, min(rect.maxY, band.bottom) - band.start) / band.stride))
            let end = min(band.count, last * band.columns)
            guard first * band.columns < end else { continue }
            for item in (first * band.columns)..<end {
                if let attributes = layoutAttributesForItem(at: IndexPath(item: item, section: index)),
                   rect.intersects(attributes.frame) { result.append(attributes) }
            }
        }
        return result
    }
}

final class IPTVSectionTitle: UICollectionReusableView {
    let label = UILabel()
    private let glyph = UIImageView()
    private let more = UIButton(type: .system)
    private var expand: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 12, weight: .bold)
        label.textColor = .white
        label.accessibilityTraits = .header
        glyph.contentMode = .scaleAspectFit
        glyph.tintColor = CarDashboardPalette.accent
        more.tintColor = CarDashboardPalette.accent
        more.titleLabel?.font = .systemFont(ofSize: 11, weight: .semibold)
        more.addAction(UIAction { [weak self] _ in self?.expand?() }, for: .touchUpInside)
        [glyph, label, more].forEach { addSubview($0) }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    func set(symbol: String, title: String, action: String? = nil, expand: (() -> Void)? = nil) {
        label.text = title
        glyph.image = UIImage(systemName: symbol)
        self.expand = expand
        more.setTitle(action, for: .normal)
        more.isHidden = action == nil
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: 2, y: 6, width: 14, height: 14)
        let buttonWidth = more.isHidden ? 0 : min(bounds.width * 0.45, more.intrinsicContentSize.width + 14)
        label.frame = CGRect(x: 22, y: 0, width: max(0, bounds.width - 22 - buttonWidth), height: bounds.height)
        more.frame = CGRect(x: bounds.width - buttonWidth, y: 0, width: buttonWidth, height: bounds.height)
    }
}

final class IPTVGroupCell: UICollectionViewCell {
    private let title = UILabel()
    private let count = UILabel()
    private let icon = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 11
        contentView.layer.cornerCurve = .continuous
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .white
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.85
        count.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        count.textColor = CarDashboardPalette.muted
        icon.contentMode = .center
        icon.layer.cornerRadius = 8
        [icon, title, count].forEach { contentView.addSubview($0) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override var isHighlighted: Bool { didSet { contentView.alpha = isHighlighted ? 0.62 : 1 } }

    override func layoutSubviews() {
        super.layoutSubviews()
        icon.frame = CGRect(x: 7, y: 9, width: 28, height: 28)
        title.frame = CGRect(x: 42, y: 7, width: max(0, bounds.width - 47), height: 17)
        count.frame = CGRect(x: 42, y: 24, width: title.frame.width, height: 15)
    }

    func configure(_ group: IPTVBrowser.Group) {
        title.text = group.title
        count.text = group.count.formatted()
        let palette = CarDashboardPalette.self
        let name = group.title.lowercased()
        let style: (String, UIColor)
        switch name {
        case _ where group.name == nil: style = ("square.grid.2x2.fill", palette.accent)
        case _ where name.contains("spor") || name.contains("futbol"): style = ("soccerball", .systemOrange)
        case _ where name.contains("music") || name.contains("müzik"): style = ("music.note", .systemPink)
        case _ where name.contains("haber") || name.contains("news"): style = ("newspaper.fill", .systemTeal)
        case _ where name.contains("film") || name.contains("movie") || name.contains("cinema"): style = ("film.fill", .systemPurple)
        case _ where name.contains("kid") || name.contains("çocuk"): style = ("teddybear.fill", .systemYellow)
        default: style = ("tv.fill", .systemCyan)
        }
        icon.image = UIImage(systemName: style.0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        icon.tintColor = style.1
        icon.backgroundColor = style.1.withAlphaComponent(0.14)
        accessibilityLabel = group.title + ", " + (count.text ?? "")
        contentView.backgroundColor = group.name == nil ? UIColor(red: 0.04, green: 0.22, blue: 0.17, alpha: 1) : palette.surface
    }
}

final class IPTVChannelCell: UICollectionViewCell {
    private let art = IPTVArtworkView(frame: .zero)
    private let title = UILabel()
    private let star = UIButton(type: .custom)
    private var toggle: (() -> Void)?
    private var channelName = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = CarDashboardPalette.surface
        contentView.layer.cornerRadius = 11
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = CarDashboardPalette.stroke.cgColor
        title.font = .systemFont(ofSize: 11.5, weight: .semibold)
        title.textColor = .white
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.88
        title.numberOfLines = 2
        title.textAlignment = .center
        title.accessibilityTraits = .button
        star.addAction(UIAction { [weak self] _ in self?.toggle?() }, for: .touchUpInside)
        star.setImage(UIImage(systemName: "star"), for: .normal)
        star.setImage(UIImage(systemName: "star.fill"), for: .selected)
        star.setPreferredSymbolConfiguration(.init(pointSize: 13, weight: .semibold), forImageIn: .normal)
        [art, title, star].forEach { contentView.addSubview($0) }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override var isHighlighted: Bool { didSet { contentView.alpha = isHighlighted ? 0.62 : 1 } }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let logoWidth = max(1, min(78, width - 40))
        art.frame = CGRect(x: floor((width - 23 - logoWidth) / 2), y: 6, width: logoWidth, height: 36)
        star.frame = CGRect(x: width - 33, y: 0, width: 33, height: 38)
        title.frame = CGRect(x: 4, y: 43, width: max(1, width - 8), height: 30)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        art.reset()
        toggle = nil
    }

    func stopArtwork() { art.reset() }
    func resumeArtwork(_ channel: IPTVChannel) { art.show(channel) }

    func configure(_ channel: IPTVChannel, isFavorite: Bool, toggle: @escaping () -> Void) {
        self.toggle = toggle
        channelName = channel.name
        title.text = channel.name
        art.show(channel)
        accessibilityIdentifier = "iptv.channel." + channel.id
        updateFavorite(isFavorite)
    }

    func updateFavorite(_ isFavorite: Bool) {
        star.isSelected = isFavorite
        star.tintColor = isFavorite ? CarDashboardPalette.accent : CarDashboardPalette.muted
        star.accessibilityLabel = (isFavorite ? String(localized: "Favorilerden kaldır") : String(localized: "Favorilere ekle")) + ", " + channelName
    }
}
