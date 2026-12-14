import SwiftUI

struct ScreenCastPhoneView: View {
    @ObservedObject private var session = ScreenCastSession.shared

    private var canStop: Bool { session.phase.isRunning || session.phase == .choosing }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 18) {
                    Image("CarPlayVideoMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .accessibilityHidden(true)
                    Text(session.statusText)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("cast.phone.status")
                    if session.phase == .ready {
                        Text("CarPlay’de Yayınla sekmesini aç. Ardından iPhone’da ekran paylaşımını onayla.")
                            .font(.subheadline)
                            .foregroundStyle(CarPlayVideoTheme.secondary)
                            .multilineTextAlignment(.center)
                    }
                    if session.phase == .sharing {
                        Text("Araç ekranına dokunarak kontrolleri açabilirsin. Yatay görüntüde ekranı doldurabilir veya orijinal orana dönebilirsin.")
                            .font(.subheadline)
                            .foregroundStyle(CarPlayVideoTheme.secondary)
                            .multilineTextAlignment(.center)
                    }
                    if canStop {
                        Button(role: .destructive) { session.stop() } label: {
                            Label("Paylaşımı durdur", systemImage: "stop.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(.white)
                                .background(Color.red.opacity(0.8), in: Capsule())
                        }
                        .accessibilityIdentifier("cast.phone.stop")
                    } else {
                        Button { session.startFromPhone() } label: {
                            Label("Ekranı paylaş", systemImage: "rectangle.on.rectangle")
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(CarPlayVideoTheme.background)
                                .background(CarPlayVideoTheme.accent, in: Capsule())
                        }
                        .disabled(!ScreenCastSession.isSupported)
                        .opacity(ScreenCastSession.isSupported ? 1 : 0.45)
                        .accessibilityIdentifier("cast.phone.start")
                    }
                }
                .font(.headline)
                .buttonStyle(PhonePressStyle())
                .padding(22)
                .phonePanel(radius: 26)
                VStack(alignment: .leading, spacing: 18) {
                    if session.phase == .sharing {
                        tip("arrow.uturn.left", "Görüntüyü 180° döndür")
                        tip("rotate.left", "Görüntüyü sola döndür")
                        tip("arrow.triangle.2.circlepath", "Otomatik yöne dön")
                    }
                    tip("bell.slash", "Bildirimler de araçta görünebilir. İstersen Rahatsız Etme’yi aç.")
                    tip("speaker.wave.2", "Ses, açık uygulamadan araç bağlantısına gider.")
                    tip("lock", "Görüntü kaydedilmez veya internete yüklenmez.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            }
            .padding(18)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background(CarPlayVideoTheme.background.ignoresSafeArea())
    }

    private func tip(_ symbol: String, _ message: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(CarPlayVideoTheme.accent)
                .frame(width: 23)
                .accessibilityHidden(true)
            Text(message).font(.subheadline).foregroundStyle(CarPlayVideoTheme.secondary)
        }
    }
}
