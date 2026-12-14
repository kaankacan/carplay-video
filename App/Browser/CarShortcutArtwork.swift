import UIKit

/// Local icons keep the home screen available even before a site has loaded.
@MainActor
enum CarShortcutArtwork {
    private static let cache = NSCache<NSString, UIImage>()

    private enum Mark {
        case symbol(String)
        case word(String)
    }

    private struct Style {
        let mark: Mark
        let start: UInt32
        let end: UInt32

        init(_ mark: Mark, _ start: UInt32, _ end: UInt32) {
            self.mark = mark
            self.start = start
            self.end = end
        }
    }

    private static let styles: [String: Style] = [
        "youtube": Style(.symbol("play.fill"), 0xFF3343, 0xE50914),
        "vimeo": Style(.word("v"), 0x24BCF4, 0x0071CE),
        "dailymotion": Style(.word("d"), 0x138CFF, 0x1043EB),
        "nowtv": Style(.word("NOW"), 0xFF5A39, 0xC50044),
        "tvplus": Style(.word("TV+"), 0xFFB527, 0xEB5500),
        "trtizle": Style(.word("TRT"), 0xE71C47, 0x900039),
        "tv8": Style(.word("TV8"), 0x627385, 0x293241),
        "bein": Style(.word("beIN"), 0x884CB0, 0x49178A),
        "uefa": Style(.symbol("soccerball"), 0x3750D5, 0x101C5B),
        "trtspor": Style(.word("SPOR"), 0x29A16F, 0x03623E),
        "ssport": Style(.word("S+"), 0x3D74F6, 0x18309D),
        "ntvspor": Style(.word("NTV"), 0x3662B3, 0x132248),
        "trthaber": Style(.symbol("newspaper.fill"), 0xF43B32, 0x9D1622),
        "nba": Style(.symbol("basketball.fill"), 0x1958B3, 0xB81644),
        "f1": Style(.word("F1"), 0xFF4423, 0xAC0901),
        "tod": Style(.word("TOD"), 0x865A2F, 0x2C2024),
        "twitch": Style(.symbol("text.bubble.fill"), 0xA966FF, 0x6123D1),
        "pluto": Style(.word("pluto"), 0xAE37FF, 0x5A14C1),
        "instagram": Style(.symbol("camera.fill"), 0x8134CF, 0xFD782C),
        "tiktok": Style(.symbol("music.note"), 0x12565C, 0x340D27),
        "spotify": Style(.symbol("headphones"), 0x1EBE62, 0x006C40),
        "google": Style(.word("G"), 0x509BFE, 0x2453CA)
    ]

    static func image(for site: BrowserShortcut, size: CGFloat) -> UIImage {
        let cacheKey = "\(site.id)-\(size)" as NSString
        if let image = cache.object(forKey: cacheKey) { return image }
        if let asset = UIImage(named: "browser-" + site.id) { return asset }
        let style = styles[site.id] ?? Style(.symbol(site.symbol), 0x39877D, 0x164441)
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let image = UIGraphicsImageRenderer(size: bounds.size).image { renderer in
            let shape = UIBezierPath(roundedRect: bounds, cornerRadius: size * 0.26)
            shape.addClip()
            let colors = [color(style.start).cgColor, color(style.end).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray, locations: nil) {
                renderer.cgContext.drawLinearGradient(gradient, start: .zero,
                                                       end: CGPoint(x: size, y: size), options: [])
            }
            UIColor.white.withAlphaComponent(0.18).setStroke()
            shape.lineWidth = 1
            shape.stroke()
            switch style.mark {
            case let .word(text):
                let font = UIFont.systemFont(ofSize: size * 0.62, weight: .heavy)
                let width = (text as NSString).size(withAttributes: [.font: font]).width
                let fitted = font.withSize(font.pointSize * min(1, size * 0.87 / width))
                let attributes: [NSAttributedString.Key: Any] = [.font: fitted, .foregroundColor: UIColor.white]
                let measured = (text as NSString).size(withAttributes: attributes)
                let origin = CGPoint(x: bounds.midX - measured.width / 2, y: bounds.midY - measured.height / 2)
                (text as NSString).draw(at: origin, withAttributes: attributes)
            case let .symbol(name):
                let config = UIImage.SymbolConfiguration(pointSize: size * 0.52, weight: .semibold)
                guard let icon = UIImage(systemName: name, withConfiguration: config) else { return }
                icon.withTintColor(.white, renderingMode: .alwaysOriginal)
                    .draw(at: CGPoint(x: bounds.midX - icon.size.width / 2, y: bounds.midY - icon.size.height / 2))
            }
        }.withRenderingMode(.alwaysOriginal)
        cache.setObject(image, forKey: cacheKey)
        return image
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}
