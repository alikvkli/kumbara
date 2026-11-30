import Foundation

/// Tutar alanında yazarken binlik ayırma (specs/06 §6.2): `41114` → `41.114`. Çıktı her zaman
/// `AmountParser`'ın okuduğu biçimdedir; metnin değerini değiştirmez.
public struct AmountInput: Sendable {
    public let decimal: Character
    public let grouping: Character

    public init(locale: Locale) {
        decimal = AmountParser(locale: locale).decimalSeparator
        grouping = decimal == "," ? "." : ","
    }

    /// Düzenlenebilir alanın ilk metni.
    public func text(_ value: Decimal, fractionDigits: ClosedRange<Int>) -> String {
        // Ayırıcılar bölgeye göre değişir (boşluk, kesme…); alan yalnız `.` ve `,` kullanır.
        var plain = value.formattedNumber(locale: Locale(identifier: "en_US_POSIX"), fractionDigits: fractionDigits)
            .replacingOccurrences(of: ",", with: "")
        if decimal == "," { plain = plain.replacingOccurrences(of: ".", with: ",") }
        return grouped(plain)
    }

    /// Kullanıcının `old` metnini `new` yapan düzenlemesinden sonra alanda görünecek metin ve imlecin
    /// yeri (baştan karakter sayısı).
    public func edit(from old: String, to new: String) -> (text: String, caret: Int) {
        let (before, after) = (Array(old), Array(new))
        var prefix = 0
        while prefix < before.count, prefix < after.count, before[prefix] == after[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < before.count - prefix, suffix < after.count - prefix,
              before[before.count - 1 - suffix] == after[after.count - 1 - suffix] { suffix += 1 }
        let inserted = String(after[prefix..<(after.count - suffix)])
        let result = apply(inserted, old: old, new: new)
        // İmlecin sağında kalan rakam sayısı korunur (araya giren ayırıcılar sayılmaz). Reddedilen
        // karakterde imleç eski metne göre yerindedir; sağındaki metin aynı olduğundan hesap da aynıdır.
        let right = after.suffix(suffix).count(where: { $0 != grouping })
        var caret = result.count
        var passed = 0
        let characters = Array(result)
        while caret > 0, passed < right {
            caret -= 1
            if characters[caret] != grouping { passed += 1 }
        }
        // İmleç ayırıcının soluna konur; sağında kalsa geri silme tuşu hep ayırıcıyı silip takılırdı.
        if caret > 0, caret < result.count, characters[caret - 1] == grouping { caret -= 1 }
        return (result, caret)
    }

    private func apply(_ inserted: String, old: String, new: String) -> String {
        guard isNumeric(new) else { return new }
        // Elle yazılan ayırıcı henüz belirsizken ("12." gibi) metin olduğu gibi durur.
        let oldIsGrouped = grouped(stripped(old)) == old
        if inserted.allSatisfy({ $0.isASCIIDigit || $0 == "-" || $0 == "−" }) {
            if oldIsGrouped || !new.contains(grouping) { return grouped(stripped(new)) }
            return new
        }
        if inserted == String(decimal) {
            guard new.count(where: { $0 == decimal }) == 1, oldIsGrouped else { return old }
            return grouped(stripped(new))
        }
        if inserted == String(grouping) {
            if !old.contains(decimal), !old.contains(grouping) { return new }
            // Zaten gruplu metinde ayırıcı tuşu ondalık niyetidir ("1.234" + "." → "1.234,").
            guard !old.contains(decimal), oldIsGrouped, new.hasPrefix(old) else { return old }
            return old + String(decimal)
        }
        // Yapıştırma: değeri ayrıştırıcı belirler.
        guard let value = AmountParser(decimalSeparator: decimal).parse(new) else { return new }
        return text(value, fractionDigits: 0...8)
    }

    private func isNumeric(_ text: String) -> Bool {
        var body = Substring(text)
        if let first = body.first, first == "-" || first == "−" { body.removeFirst() }
        return body.allSatisfy { $0.isASCIIDigit || $0 == "." || $0 == "," }
    }

    private func stripped(_ text: String) -> String { String(text.filter { $0 != grouping }) }

    /// Gruplamasız metnin tam kısmını üçerli ayırır; kesir ve işaret olduğu gibi kalır.
    private func grouped(_ text: String) -> String {
        let end = text.firstIndex(of: decimal) ?? text.endIndex
        var digits = Array(text[..<end])
        var sign = ""
        if let first = digits.first, first == "-" || first == "−" { sign = String(digits.removeFirst()) }
        var output = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { output.append(grouping) }
            output.append(digit)
        }
        return sign + output + String(text[end...])
    }
}
