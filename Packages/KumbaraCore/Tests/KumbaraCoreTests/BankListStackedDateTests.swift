import Foundation
import Testing
@testable import KumbaraCore

/// Mobil bankacılık listesi: gün solda tek başına, "KAS 2026" altında; açıklama grup başlığı
/// ("Transfer İşlemleri"), asıl karşı taraf alttaki "Alıcı :" satırında.
@Suite("Hesap hareketi listesi: üst üste tarih sütunu")
struct BankListStackedDateTests {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return c
    }()
    let now = ISO8601DateFormatter().date(from: "2026-11-30T07:30:00+03:00")!

    func line(_ text: String, x: Double, y: Double) -> TextLine {
        TextLine(text: text, box: TextBox(x: x, y: y, width: 0.3, height: 0.02), confidence: 1)
    }

    @Test("Gün ve ay-yıl birleşir; gün açıklamaya karışmaz; alıcı adı kullanılır")
    func stackedDate() {
        let lines = [
            line("28", x: 0.05, y: 0.10), line("Transfer İşlemleri", x: 0.2, y: 0.10), line("-₺9.450,00", x: 0.7, y: 0.10),
            line("KAS 2026", x: 0.05, y: 0.14), line("Alıcı : Ayşe Yılmaz Yapı ve Kredi Bankası A.Ş.", x: 0.2, y: 0.14),
            line("07:17", x: 0.05, y: 0.18), line("No: 1783743598 MOBIL", x: 0.2, y: 0.18),
            line("27", x: 0.05, y: 0.24), line("Kart İşlemleri", x: 0.2, y: 0.24), line("-₺12.681,86", x: 0.7, y: 0.24),
            line("KAS 2026", x: 0.05, y: 0.28),
        ]
        let drafts = CaptureParser(calendar: calendar, now: now).parseBankList(TextRow.group(lines))
        #expect(drafts.count == 2)
        #expect(drafts[0].merchant?.value == "Ayşe Yılmaz")
        #expect(calendar.component(.day, from: drafts[0].date.value) == 28)
        #expect(drafts[0].date.confidence > 0.5)
        #expect(drafts[1].merchant?.value.hasPrefix("27") == false)
        #expect(calendar.component(.day, from: drafts[1].date.value) == 27)
    }
}
