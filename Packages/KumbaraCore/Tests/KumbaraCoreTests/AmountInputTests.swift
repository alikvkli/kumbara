import Foundation
import Testing
@testable import KumbaraCore

@Suite("Tutar alanı: yazarken binlik ayırma")
struct AmountInputTests {
    let tr = AmountInput(locale: Locale(identifier: "tr_TR"))
    let en = AmountInput(locale: Locale(identifier: "en_US"))

    /// Karakterleri sona tek tek yazar.
    private func type(_ keys: String, _ input: AmountInput) -> String {
        keys.reduce("") { input.edit(from: $0, to: $0 + String($1)).text }
    }

    @Test("Türkçe yazım", arguments: [
        ("1", "1"), ("999", "999"), ("1000", "1.000"), ("41114", "41.114"), ("1234567", "1.234.567"),
        ("41114,5", "41.114,5"), ("41114,55", "41.114,55"), ("0,5", "0,5"), (",5", ",5"), ("1,2345", "1,2345"),
        ("-1250", "-1.250"), ("12,,5", "12,5"),
        ("12.5", "12.5"),                    // fiziksel klavye: ayrıştırıcı ondalık okur
        ("62.000", "62.000"), ("1234.5", "1.234,5"),
        ("12a", "12a"),
    ])
    func turkish(keys: String, expected: String) { #expect(type(keys, tr) == expected) }

    @Test("İngilizce yazım", arguments: [("41114.5", "41,114.5"), ("1000", "1,000"), ("62,000", "62,000")])
    func english(keys: String, expected: String) { #expect(type(keys, en) == expected) }

    @Test("Silme, araya yazma, yapıştırma", arguments: [
        ("1.234", "1.23", "123", 3),
        ("1.234", "1234", "1.234", 1),       // ayırıcı silinemez, imleç soluna geçer
        ("41.114", "411.114", "411.114", 3),
        ("123", "1923", "1.923", 3),
        ("1.234.567", "1.2567", "12.567", 2),
        ("1.234", "", "", 0),
        ("", "1.249,90", "1.249,9", 7),
        ("1.234", "12,5", "12,5", 4),
        ("12.", "12", "12", 2),
        ("1.234,5", "1.234.,5", "1.234,5", 5),
    ])
    func editing(old: String, new: String, text: String, caret: Int) {
        let result = tr.edit(from: old, to: new)
        #expect(result.text == text)
        #expect(result.caret == caret)
    }

    @Test("İlk metin ayrıştırıcıdan aynı değerle döner", arguments: ["0", "5964.82", "41114", "1234567.5", "0.00012345", "-2500", "999"])
    func roundTrip(canonical: String) throws {
        let value = try #require(Decimal(canonical: canonical))
        for id in ["tr_TR", "en_US", "fr_FR", "de_CH"] {
            let locale = Locale(identifier: id)
            let text = AmountInput(locale: locale).text(value, fractionDigits: 0...8)
            #expect(AmountParser(locale: locale).parse(text) == value, "\(id): \(text)")
            #expect(AmountInput(locale: locale).edit(from: "", to: text).text == text)
        }
    }

    @Test("Yazılan her rakam dizisi değerini korur")
    func typedValueIsPreserved() {
        for number in [7, 42, 999, 1_000, 10_020, 123_456, 9_999_999] {
            #expect(AmountParser(locale: Locale(identifier: "tr_TR")).parse(type(String(number), tr)) == Decimal(number))
        }
    }
}
