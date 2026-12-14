import Foundation

enum VehicleTrialCase: String, CaseIterable, Identifiable {
    case nativeLocal, webLocal, remoteMP4, remoteHLS, youTube, youTubeEmbed
    case carLocal, carMP4, carHLS, carPlayAddress, audioOnly

    var id: Self { self }

    static let carTests = allCases.filter(\.startsOnCar)
    static let phoneTests = allCases.filter { !$0.startsOnCar }

    var startsOnCar: Bool {
        switch self {
        case .carLocal, .carMP4, .carHLS, .carPlayAddress, .audioOnly: return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .nativeLocal: return "Yerel video · iPhone oynatıcısı"
        case .webLocal: return "Yerel video · web oynatıcısı"
        case .remoteMP4: return "İnternetten MP4"
        case .remoteHLS: return "HLS yayını"
        case .youTube: return "YouTube · izleme sayfası"
        case .youTubeEmbed: return "YouTube · gömülü oynatıcı"
        case .carLocal: return "Yerel klip"
        case .carMP4: return "İnternetten MP4"
        case .carHLS: return "HLS yayını"
        case .carPlayAddress: return "Tarayıcıdan adres girişi"
        case .audioOnly: return "Yalnızca ses"
        }
    }

    var instructions: String {
        switch self {
        case .nativeLocal, .remoteMP4, .remoteHLS:
            return "iPhone’da oynatıcıyı aç ve oynat düğmesine dokun. Ardından AirPlay listesini aç. Aracın görünüyorsa onu seç."
        case .webLocal:
            return "Görüntüyü kontrol etmek için “Sessiz klibi oynat” düğmesine dokun. Sesi de karşılaştırmak istersen “Sesli klibi oynat” seçeneğini dene. AirPlay listesinden aracını seçebilirsin."
        case .youTube, .youTubeEmbed:
            return "CarPlayVideo tarayıcısını aç. YouTube’da oynat düğmesine dokun. AirPlay listesinde aracın görünüyorsa onu seç."
        case .carLocal, .carMP4, .carHLS:
            return "Araç ekranında CarPlayVideo → Evet, park halindeyim → Araçta video testleri → \(title) yolunu izle. Sonucu araçtaki “Sonucu kaydet” satırından veya buradan kaydedebilirsin."
        case .carPlayAddress:
            return "Araç ekranında CarPlayVideo → Evet, park halindeyim → Tarayıcı → Adres gir yolunu izle. youtube.com yaz ve öneriyi seç. Sayfanın hangi ekranda açıldığını kaydet."
        case .audioOnly:
            return "Araç ekranında CarPlayVideo → Modu değiştir → Hayır, yalnızca ses → Araçta ses testi yolunu izle. Yeni bağlantıda doğrudan “Hayır, yalnızca ses” seçeneğiyle başla."
        }
    }

    var expected: String {
        switch self {
        case .nativeLocal:
            return "Sekiz saniyelik klip iPhone’da görüntü ve sesle oynar. Uyumlu bir video çıkışı seçtiğinde görüntü araç ekranına geçer."
        case .webLocal:
            return "İki klip de internet kullanmaz. Sessiz klipte süre ve kare sayısı ilerler. Sesli klipte ayrıca kısa bir ses duyulur."
        case .remoteMP4, .remoteHLS:
            return "İnternet bağlantısı üzerinden video açılır ve oynatma süresi ilerler. AirPlay’den aracı seçtiğinde görüntünün araç ekranına geçip geçmediğini kontrol et."
        case .youTube, .youTubeEmbed:
            return "“Me at the zoo” videosunda hareket ve ses başlar. Uyarı çıkarsa metnini nota yaz. Görüntünün araç ekranına geçip geçmediğini ayrıca kaydet."
        case .carLocal:
            return "Sekiz saniyelik yerel klip, video destekleyen araç ekranında başlar ve sesi araçtan gelir."
        case .carMP4, .carHLS:
            return "İnternet videosu araç ekranından seçildiğinde oynar ve ses araçtan gelir."
        case .carPlayAddress:
            return "CarPlayVideo iPhone’da ön plandaysa YouTube sayfası orada açılır. Uygulamayı sonradan açtıysan bunu nota ekleyebilirsin."
        case .audioOnly:
            return "Araçta klibin sesi duyulur. Araç ekranında hareketli video görünmez."
        }
    }
}
