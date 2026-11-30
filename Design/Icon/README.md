# Uygulama ikonu

**Konsept:** Kumbara'nın K'si; üst kolu altın bir sikke. Tek harf işareti küçük boyutta da
marka olarak okunur, sikke biriktirmeyi anlatır. Düz petrol yeşili zemin, geometrik formlar;
sözcük, gradyan, emoji yok (specs/06 §8).

| Dosya | Ne |
|---|---|
| `layers/coin.svg`, `layers/k.svg` | Kaynak katmanlar (1024×1024 pt tuval) |
| `../../App/Resources/AppIcon.icon` | Icon Composer paketi: iki cam katman, düz zemin. Xcode bunu derler. |
| `export/*.png` | Önizleme ve yedek düz PNG'ler (açık, koyu, renklendirilmiş) |
| `compose.html` | Katmanları tarayıcıda birleştirip PNG üretmek için |

Renkler: zemin `#1F5E5B` (AccentColor), koyu zemin `#122B2A`, harf `#F7F3EA`, sikke `#E9B949`.

Reddedilen denemeler: yuvaya giren sikke (ilk ikon; küçükte kask ya da çanta gibi okunuyordu),
yükselen çubuklar (bilinen bir analitik logosuna benziyordu), sikke yığını (menü simgesi gibi),
kase ve sikke (yumurta gibi).

`.icon` paketini Apple'ın işleyicisiyle PNG'ye çevirmek: Icon Composer içindeki `ictool --export-image`.
