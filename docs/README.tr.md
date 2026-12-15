[English](../README.md)

![CarPlay Video](media/cover.svg)

# CarPlay Video

Swift ile yazılmış bu projede iPhone medya oynatıcısını ve araç ekranı arayüzünü birlikte geliştirebilirsin. İstersen yalnızca bağlantı ve kanal listesi işleme özelliklerini kendi uygulamana ekleyebilirsin.

Hazır bir uygulama arıyorsan [CarFlick’i App Store’da inceleyebilirsin](https://apps.apple.com/app/id6846163306). Mağaza sürümü ayrı geliştirilir ve kendi fiyatlandırmasına sahiptir.

## İlk çalıştırma

Mac’te Xcode 27, iOS 27 simülatörü ve [XcodeGen](https://github.com/yonaskolb/XcodeGen) kurulu olmalı.

```sh
git clone https://github.com/kaankacan/carplay-video.git
cd carplay-video
bash scripts/generate-project.sh
open CarPlayVideo.xcodeproj
```

Bir iPhone simülatörü seç. **CarPlayVideo** ile telefon uygulamasını, **CarDisplay** ile araç ekranı önizlemesini açıp **⌘R** tuşlarına bas. Önizleme için simülatörü yatay konuma getir.

- **Tarayıcı** ile bir web adresi açabilir, arama yapabilir ve favori ekleyebilirsin.
- **TV / IPTV** bölümünde kendi M3U dosyanı veya bağlantını ekleyebilirsin. Kanal listesi ve favoriler cihazda saklanır.
- **Yayınla** ile ekran paylaşımını destekleyen bir iPhone’da sistem izni vererek paylaşım başlatabilirsin.

Araç ekranının simülatördeki önizlemesi, gerçek CarPlay bağlantısını doğrulamaz. Araç testleri için [cihaz kurulumunu](device-setup.md) incele.

### Önizlemede kanal izleme

**CarDisplay** içinde **TV / IPTV** bölümünü açıp görüntülü bir kanal seç. Yayın kırpılmadan ekranı dolduracak şekilde esner. Orijinal orana dönmek için görüntüye dokunup çapraz ok simgesine bas. Sağ üstteki küçük geri oku ekranda kalır ve seni kanal listesine döndürür.

## Swift paketi

`CarVideoCore` kanal listelerini, paylaşılan bağlantıları ve ekran yönü durumunu işler. Üçüncü taraf bağımlılığı yoktur. Örnek kullanımı [ana sayfada](../README.md#use-the-swift-package) bulabilirsin.

[Katkı rehberi](../CONTRIBUTING.md) · [Mimari](architecture.md) · [Gizlilik](../SECURITY.md) · [Lisans](../LICENSE)
