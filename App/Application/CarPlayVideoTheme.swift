import SwiftUI

enum CarPlayVideoTheme {
    static let background = Color(red: 0.043, green: 0.059, blue: 0.071)
    static let surface = Color(red: 0.092, green: 0.116, blue: 0.133)
    static let foreground = Color(red: 0.97, green: 0.99, blue: 0.98)
    static let accent = Color(red: 0.24, green: 0.90, blue: 0.60)
    static let secondary = Color(red: 0.68, green: 0.73, blue: 0.75)
    static let edge = Color.white.opacity(0.09)
}

extension View {
    func phonePanel(radius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(CarPlayVideoTheme.surface, in: shape)
            .overlay { shape.strokeBorder(CarPlayVideoTheme.edge, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(shape)
    }

    func phoneListBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(CarPlayVideoTheme.background.ignoresSafeArea())
    }
}

struct PhoneFeatureIcon: View {
    let symbol: String
    var color = CarPlayVideoTheme.accent

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 40, height: 40)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct PhonePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
