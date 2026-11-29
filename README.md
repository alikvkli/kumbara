# Kumbara

iOS ve macOS için, sunucusu olmayan kişisel finans uygulaması: gelir–gider takibi,
birikim/yatırım portföyü (gram altın, döviz, kripto…) ve fiş/ekran görüntüsünden
otomatik harcama kaydı.

Proje **spec-driven** geliştirilir: önce `specs/` altındaki dokümanlar yazılır ve
onaylanır, kod her zaman bir spec maddesine (`REQ-…`) referans verir.

| Doküman | İçerik |
|---|---|
| [00-constitution](specs/00-constitution.md) | Değişmez ilkeler |
| [01-product](specs/01-product.md) | Kapsam, kullanıcı hikâyeleri, kabul kriterleri |
| [02-market-data](specs/02-market-data.md) | Ücretsiz piyasa verisi kaynakları, yedekleme zinciri |
| [03-portfolio-math](specs/03-portfolio-math.md) | Maliyet, kâr/zarar, reel getiri formülleri |
| [04-capture-ocr](specs/04-capture-ocr.md) | Kamera / ekran görüntüsü / OCR ile harcama yakalama |
| [05-architecture](specs/05-architecture.md) | Modüller, veri modeli, platform kararları |
| [06-design-language](specs/06-design-language.md) | Arayüz dili — "AI slop" olmayan tasarım kuralları |
| [07-roadmap](specs/07-roadmap.md) | Kilometre taşları ve görev listesi |
| [open-questions](specs/open-questions.md) | Karar bekleyen sorular |

## Geliştirme

Gereksinimler: Xcode 27 (iOS 27 / macOS 27 SDK), [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(yalnız proje üretimi için; uygulamaya bağımlılık olarak girmez).

```sh
brew install xcodegen
xcodegen generate          # project.yml → Kumbara.xcodeproj
open Kumbara.xcodeproj
```

Çekirdek iş kuralları (`Packages/KumbaraCore`) Xcode olmadan da test edilir (macOS veya Linux):

```sh
swift test --package-path Packages/KumbaraCore
```

### iCloud eşitleme ve imzalama

Ekip `Y4R9S37845` ve `ICLOUD` bayrağı `project.yml`'de açıktır; kullanıcı için eşitleme varsayılan kapalıdır
(Ayarlar › iCloud). Yetkiler `Config/Kumbara-iCloud.entitlements` (iOS) ve `Config/Kumbara-iCloud-macOS.entitlements`
(macOS) dosyalarındadır; iOS ve macOS push anahtarının adı farklıdır. Bu dosyaları `CODE_SIGN_ENTITLEMENTS` ile bağla,
XcodeGen'in `entitlements:` anahtarıyla değil (`properties` verilmezse dosyayı boşaltır). CI imzasız derler.

macOS imzası için Mac'in ekibin cihaz listesinde kayıtlı olması gerekir. Mağazadan önce CloudKit şeması
Console'da Production'a taşınmalı ve dağıtım imzasındaki push ortamının `production` olduğu doğrulanmalıdır.

Yapı:

```
App/                  SwiftUI uygulaması (tek multiplatform target)
  Features/           Bölümler (Özet, İşlemler, Birikim, Bütçe, Arama, Hızlı ekleme, Ayarlar)
  Platform/iOS        TabView, alt aksesuar, araç çubuğu (specs/06 §6)
  Platform/macOS      NavigationSplitView, denetçi, menü komutları (specs/06 §7)
Packages/KumbaraCore  Saf Swift: Money, CurrencyCode, AssetCode, Quantity, AmountParser, biçimlendirme
specs/                Spesifikasyonlar — önce burası değişir
```
