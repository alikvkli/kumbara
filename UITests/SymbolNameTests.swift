import UIKit
import XCTest

/// Geçersiz SF Symbol adı derlemede hata vermez, ekranda boş kalır. Ayarlar, sekme çubuğu ve varsayılan
/// kategorilerde kullanılan adlar bu cihazın sembol kümesinde var mı (uygulamayı açmadan).
final class SymbolNameTests: XCTestCase {
    func testSymbolNamesExist() {
        let names = [
            // Sekme çubuğu (AppSection)
            "house", "arrow.up.arrow.down", "chart.line.uptrend.xyaxis", "calendar", "gauge.with.needle",
            // Ayarlar
            "wallet.bifold", "tag", "arrow.triangle.2.circlepath", "lock", "icloud", "externaldrive", "info.circle", "slider.horizontal.3",
            // Varsayılan kategoriler (DefaultCategories)
            "cart", "carrot", "bubbles.and.sparkles", "fork.knife", "fork.knife.circle", "cup.and.saucer",
            "takeoutbag.and.cup.and.straw", "car", "fuelpump", "tram", "car.side", "parkingsign", "house", "key",
            "building.2", "bolt", "flame", "drop", "wifi", "cross.case", "pills", "stethoscope",
            "play.rectangle.on.rectangle", "tshirt", "graduationcap", "theatermasks", "scissors", "gift",
            "ellipsis.circle", "banknote", "briefcase", "building", "percent",
        ] + CategorySymbols.all  // Kategori düzenleyicideki sembol seçici
        let missing = names.filter { UIImage(systemName: $0) == nil }
        XCTAssertEqual(missing, [], "Bulunamayan SF Symbol adları: \(missing)")
    }
}
