import Foundation

/// Bir alanın önerisi ve güveni (REQ-C4). `boxes`: kanıt olarak görüntüde çerçevelenecek yerler.
public struct Suggestion<Value: Hashable & Sendable>: Hashable, Sendable {
    public var value: Value
    /// 0…1. 0,6 altı arayüzde vurgulanır.
    public var confidence: Double
    public var boxes: [TextBox]

    public init(_ value: Value, confidence: Double, boxes: [TextBox] = []) {
        self.value = value
        self.confidence = confidence
        self.boxes = boxes
    }

    public var isLowConfidence: Bool { confidence < 0.6 }
}

/// OCR'dan önerilen işlem taslağı; kullanıcı onaylayınca kayda dönüşür (C5).
public struct CapturedDraft: Hashable, Sendable {
    public var kind: TransactionKind
    public var amount: Suggestion<Decimal>?
    public var currency: CurrencyCode
    public var date: Suggestion<Date>
    public var merchant: Suggestion<String>?
    /// `DefaultCategories` seed anahtarı (satıcı hafızası uygulamada önce gelir).
    public var categoryKey: String?
    public var vat: Decimal?
    /// Fişte yazan ödeme yolu; yazmıyorsa `nil`.
    public var payment: PaymentMethod? = nil
    /// Cihaz üstü modelle çapraz kontrol yapıldıysa sonucu (specs/04 §2.5).
    public var modelCheck: ModelCheck? = nil
}

public enum PaymentMethod: String, Hashable, Sendable {
    case cash, card
}

public enum DocumentKind: String, Sendable, Codable {
    case receipt
    case bankList
    case notification
    case unknown
}

public struct CaptureResult: Sendable {
    public var kind: DocumentKind
    public var drafts: [CapturedDraft]
    public var rows: [TextRow]
}

/// `[TextLine]` → `[CapturedDraft]` (specs/04 §2). Saf Swift; Vision'dan bağımsız.
public struct CaptureParser: Sendable {
    public var calendar: Calendar
    public var now: Date

    public init(calendar: Calendar = .current, now: Date = .now) {
        self.calendar = calendar
        self.now = now
    }

    public func parse(_ lines: [TextLine]) -> CaptureResult {
        let rows = TextRow.group(lines.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty })
        let kind = classify(rows)
        let drafts: [CapturedDraft]
        switch kind {
        case .receipt: drafts = parseReceipt(rows).map { [$0] } ?? []
        case .bankList: drafts = parseBankList(rows)
        case .notification: drafts = parseNotification(rows).map { [$0] } ?? []
        case .unknown: drafts = parseReceipt(rows).map { [$0] } ?? []
        }
        return CaptureResult(kind: kind, drafts: drafts, rows: rows)
    }

    // MARK: Sınıflandırma (specs/04 §2.2)

    private static let receiptMarkers = ["toplam", "topkdv", "kdv", "fis no", "z no", "eku no", "ettn", "fatura", "nakit", "para ustu"]
    private static let notificationMarkers = ["harcama yapilmistir", "harcama yaptiniz", "kartinizdan", "tutarinda", "islem yapilmistir",
                                              "isyerinde", "isyerinden", "odemeniz"]

    func classify(_ rows: [TextRow]) -> DocumentKind {
        let keys = rows.map(\.key)
        let all = keys.joined(separator: "\n")
        let receiptScore = Self.receiptMarkers.filter { marker in keys.contains { CaptureText.contains($0, word: marker).found } }.count
        let notificationScore = Self.notificationMarkers.filter { all.contains($0) }.count
        let amountRows = rows.filter { !Extract.amounts(in: $0.text).isEmpty }
        let signedRows = amountRows.filter { row in Extract.amounts(in: row.text).contains { $0.sign != .none } }
        let year = calendar.component(.year, from: now)
        let dateRows = keys.filter { !Extract.dates(in: $0, defaultYear: year).isEmpty }.count

        if notificationScore >= 1 && amountRows.count <= 2 { return .notification }
        if receiptScore >= 2 { return .receipt }
        if amountRows.count >= 3 && (signedRows.count >= 2 || dateRows >= 2) { return .bankList }
        if receiptScore >= 1 { return .receipt }
        return amountRows.isEmpty ? .unknown : .receipt
    }

    // MARK: Fiş

    /// Öncelik sırası: en spesifik toplam etiketi kazanır.
    private static let totalLabels: [(label: String, confidence: Double)] = [
        ("genel toplam", 0.97), ("odenecek kdv dahil tutar", 0.96), ("odenecek tutar", 0.95), ("toplam tutar", 0.95), ("toplam", 0.93),
        ("odenecek", 0.9), ("total", 0.9), ("tutar", 0.75),
    ]
    /// Toplam olmayan ama "toplam" geçebilen satırlar.
    private static let excludedForTotal = ["kdv", "topkdv", "ara toplam", "para ustu", "indirim", "matrah"]
    private static let paymentLabels = ["kredi karti", "k.karti", "banka karti", "nakit", "temassiz", "kart"]

    func parseReceipt(_ rows: [TextRow]) -> CapturedDraft? {
        let keys = rows.map(\.key)

        // Tutar
        var amount: Suggestion<Decimal>?
        labelLoop: for (label, baseConfidence) in Self.totalLabels {
            for (index, row) in rows.enumerated() {
                let key = keys[index]
                let match = CaptureText.contains(key, word: label)
                guard match.found else { continue }
                guard !Self.isExcludedFromTotal(key) else { continue }
                // Tutar aynı satırda; yoksa hemen alttaki satırda (dar fişlerde kayabilir).
                // Tutar aynı satırda; yoksa hemen altta (dar fişlerde kayar). Altta yoksa üstte: eğik
                // fişte tutar etiketin üstüne de kayabilir. Kendi etiketi olan komşu satır atlanır.
                var candidates = Extract.amounts(in: row.text).map { ($0, row) }
                if candidates.isEmpty {
                    let neighbours = [index + 1, index - 1].filter { rows.indices.contains($0) && !Self.isLabelled(keys[$0]) }
                    if let nearest = neighbours.first(where: { !Extract.amounts(in: rows[$0].text).isEmpty }) {
                        candidates = Extract.amounts(in: rows[nearest].text).map { ($0, rows[nearest]) }
                    }
                }
                guard let (found, sourceRow) = candidates.last(where: { !Self.isVATBreakdown($0.1) }) else { continue }
                var confidence = match.exact ? baseConfidence : baseConfidence - 0.12
                // Ödeme satırı aynı tutarı söylüyorsa güven artar.
                let paid = Self.paidAmount(rows, keys: keys, excluding: index)
                let gross = Self.vatGross(rows)
                if paid?.value == found.value || gross == found.value {
                    confidence = min(0.99, confidence + 0.04)
                } else if let paid, paid.value == gross {
                    // Etiketli satırın rakamı yanlış okunmuş: ödeme ve KDV dökümü aynı tutarda birleşiyor.
                    amount = Suggestion(paid.value, confidence: 0.75, boxes: [paid.box])
                    break labelLoop
                }
                amount = Suggestion(found.value, confidence: confidence, boxes: [sourceRow.box])
                break labelLoop
            }
        }
        if amount == nil, let paid = Self.paidAmount(rows, keys: keys, excluding: nil) {
            // Toplam satırı okunamadı ama ödeme satırı okundu.
            amount = Suggestion(paid.value, confidence: Self.vatGross(rows) == paid.value ? 0.85 : 0.7, boxes: [paid.box])
        }
        if amount == nil {
            // Yedek: KDV/ara toplam dışındaki en büyük tutar (güven düşük).
            let candidates = rows.enumerated()
                .filter { !Self.excludedForTotal.contains(where: keys[$0.offset].contains) && !Self.isVATBreakdown($0.element) }
                .flatMap { item in Extract.amounts(in: item.element.text).map { ($0.value, item.element.box) } }
            let best = candidates.max(by: { $0.0 < $1.0 })
            // KDV dökümünün toplamı en büyük kalemden küçük olamaz; varsa daha iyi bir tahmindir.
            if let gross = Self.vatGross(rows), gross >= best?.0 ?? 0 {
                amount = Suggestion(gross, confidence: 0.55, boxes: rows.filter(Self.isVATBreakdown).map(\.box))
            } else if let best {
                amount = Suggestion(best.0, confidence: 0.4, boxes: [best.1])
            }
        }

        // KDV
        var vat: Decimal?
        if let index = keys.firstIndex(where: { $0.contains("topkdv") || ($0.contains("kdv") && !$0.contains("dahil") && !$0.contains("%")) }) {
            vat = Extract.amounts(in: rows[index].text).last?.value
        }

        var draft = CapturedDraft(kind: .expense, amount: amount, currency: currency(in: keys),
                             date: date(in: rows, keys: keys), merchant: merchant(in: rows, keys: keys),
                             categoryKey: nil, vat: vat)
            .withCategory(from: rows)
        draft.payment = Self.payment(keys)
        return draft
    }

    /// "KDV" geçen satır toplam değildir; istisna "Ödenecek KDV Dahil Tutar" gibi KDV dahil toplamlar.
    private static func isExcludedFromTotal(_ key: String) -> Bool {
        if key.contains("genel toplam") { return false }
        let inclusive = key.replacingOccurrences(of: "kdv dahil", with: "")
        let isInclusiveTotal = inclusive != key && !inclusive.contains("kdv") && !key.contains("matrah")
            && ["odenecek", "toplam", "tutar"].contains { CaptureText.contains(inclusive, word: $0).found }
        return excludedForTotal.contains { (isInclusiveTotal ? inclusive : key).contains($0) }
    }

    /// Fişin altındaki KDV dökümü satırı: "%1. 406.25 *4.06 *410.31" (oran, matrah, KDV, KDV dahil).
    static func isVATBreakdown(_ row: TextRow) -> Bool {
        let amounts = Extract.amounts(in: row.text)
        guard amounts.count >= 3, row.key.range(of: #"^\W*[%x]?\s?\d{1,2}\b"#, options: .regularExpression) != nil else { return false }
        let tail = amounts.suffix(3).map(\.value)
        return abs(tail[0] + tail[1] - tail[2]) <= Decimal(string: "0.02")!
    }

    /// KDV dökümündeki "KDV dahil" sütununun toplamı.
    private static func vatGross(_ rows: [TextRow]) -> Decimal? {
        let values = rows.filter(isVATBreakdown).compactMap { Extract.amounts(in: $0.text).last?.value }
        return values.isEmpty ? nil : values.reduce(0, +)
    }

    /// Ödeme satırındaki tutar. Para üstü varsa nakit satırı verilen paradır, toplam değildir. Birden çok ödeme
    /// satırı varsa (bölünmüş ödeme) tek tutar seçilmez.
    private static func paidAmount(_ rows: [TextRow], keys: [String], excluding index: Int?) -> (value: Decimal, box: TextBox)? {
        let hasChange = keys.contains { $0.contains("para ustu") }
        var found: [(value: Decimal, box: TextBox)] = []
        for (offset, row) in rows.enumerated() where offset != index {
            let key = keys[offset]
            guard paymentLabels.contains(where: key.contains), !key.contains("toplam"), !key.contains("para ustu"),
                  !(hasChange && key.contains("nakit")), let last = Extract.amounts(in: row.text).last else { continue }
            found.append((last.value, row.box))
        }
        guard let first = found.first, Set(found.map(\.value)).count == 1 else { return nil }
        return first
    }

    /// Kart izi: ödeme etiketi ya da maskeli kart numarası.
    private static func payment(_ keys: [String]) -> PaymentMethod? {
        let card = keys.contains { key in
            ["kredi karti", "k.karti", "banka karti", "temassiz"].contains { CaptureText.contains(key, word: $0).found }
                || key.range(of: #"\d{4,6}\s?[*x]{4,}\s?\d{4}"#, options: .regularExpression) != nil
        }
        if card { return .card }
        return keys.contains { $0.contains("nakit") || $0.contains("para ustu") } ? .cash : nil
    }

    /// Satırda kendi etiketi var mı (KDV, ödeme, toplam…): komşu tutar ararken bunlar atlanır.
    private static func isLabelled(_ key: String) -> Bool {
        key.contains(where: \.isLetter) && (excludedForTotal.contains(where: key.contains)
            || paymentLabels.contains(where: key.contains) || totalLabels.contains { key.contains($0.label) })
    }

    private func currency(in keys: [String]) -> CurrencyCode {
        let all = keys.joined(separator: " ")
        if all.contains("usd") || all.contains("$") { return .USD }
        if all.contains("eur") || all.contains("€") { return .EUR }
        return .TRY
    }

    /// Adres ya da fiş bilgisi satırı. Kısa kelimeler bütün olarak aranır: alt dize araması "MAHALLE MARKET",
    /// "OTEL", "TARİHİ KÖFTECİ" gibi satıcıları adres sanıyordu. Girdi katlanmış anahtardır (küçük harf, aksansız).
    static func isAddressOrReceiptInfo(_ key: String) -> Bool {
        let anywhere = ["mah.", "cad.", "sok.", "sk.", "no:", "no :", "v.d", "vd:", "vergi", "mersis", "www", "http", ".com",
                        "kasiyer", "kat:", "ttsg", "e-arsiv", "fatura"]
        if anywhere.contains(where: key.contains) { return true }
        return key.range(of: #"\b(mah|mh|mahallesi|cad|cd|caddesi|sok|sk|sokak|sokagi|blv|bulvari?|apt|fisi?|magazasi?|subesi?|adresi?|posta kodu)\b"#
                         + #"|\btel(efon)?(?=$|[\s\d:.])|\b(tarihi?|saati?)\s*(:|\d|$)|\btarih\b"#,
                         options: .regularExpression) != nil
    }

    func merchant(in rows: [TextRow], keys: [String]) -> Suggestion<String>? {
        // 1. Bilinen zincir herhangi bir satırda (ilk 6 satır öncelikli).
        for (index, row) in rows.prefix(6).enumerated() {
            if let entry = MerchantDirectory.lookup(row.text) {
                return Suggestion(entry.displayName, confidence: 0.92, boxes: [rows[index].box])
            }
        }
        // Aynı satırlar bir-iki harf hatasıyla ("BIN BIRLESIK").
        for row in rows.prefix(6) {
            if let entry = MerchantDirectory.fuzzyLookup(row.text) {
                return Suggestion(entry.displayName, confidence: 0.85, boxes: [row.box])
            }
        }
        // 2. Üst satırlardan adres/fiş bilgisi olmayan, harf ağırlıklı ilk satır.
        for row in rows.prefix(5) {
            let key = row.key
            let letters = row.text.filter(\.isLetter).count
            let digits = row.text.filter(\.isNumber).count
            guard letters >= 3, digits <= letters / 3,
                  !Self.isAddressOrReceiptInfo(key) else { continue }
            let cleaned = Self.cleanMerchant(row.text)
            guard !cleaned.isEmpty else { continue }
            return Suggestion(cleaned, confidence: 0.6, boxes: [row.box])
        }
        return nil
    }

    /// "MİGROS TİC. A.Ş." → "Migros Tic." değil "Migros": unvan ekleri atılır, büyük harf yumuşatılır.
    static func cleanMerchant(_ raw: String) -> String {
        let suffixes: Set<String> = ["a.ş.", "a.s.", "aş", "a.ş", "ltd.", "ltd", "şti.", "şti", "sti.", "tic.", "tic", "san.", "san",
                                     "ve", "anonim", "şirketi", "limited", "pazarlama", "a.s"]
        var words = raw.split(separator: " ").map(String.init)
        // "SAMSUN SPOR KUL.DER.İKT." → kısaltma zinciri (noktalı kısa parçalar) unvandır.
        func isAbbreviation(_ word: String) -> Bool {
            let parts = word.split(separator: ".", omittingEmptySubsequences: true)
            return word.contains(".") && parts.count >= 2 && parts.allSatisfy { $0.count <= 4 && $0.allSatisfy(\.isLetter) }
        }
        while let last = words.last,
              suffixes.contains(last.lowercased(with: Locale(identifier: "tr_TR"))) || (words.count > 1 && isAbbreviation(last)) {
            words.removeLast()
        }
        return words.map { word in
            // "105-ESPARK-KIOSK": parçalar ayrı ayrı yumuşatılır.
            word.split(separator: "-", omittingEmptySubsequences: false).map { softened(String($0)) }.joined(separator: "-")
        }
        .joined(separator: " ")
    }

    /// "MAĞAZA" → "Mağaza". Türkçe harf basmayan kaynaklarda "I" hem ı hem i'dir: komşu ünlüye bakılır
    /// ("ESKISEHIR" → "Eskisehir", "TASIMA" → "Tasima" değil "Tasıma").
    private static func softened(_ word: String) -> String {
        let turkish = Locale(identifier: "tr_TR")
        guard word == word.uppercased(with: turkish), word.count > 3 else { return word }
        if word.contains(where: { "ÇĞİÖŞÜ".contains($0) }) { return String(word.prefix(1)) + word.dropFirst().lowercased(with: turkish) }
        let letters = Array(word)
        var output = ""
        var previous: Character?
        for (index, letter) in letters.enumerated() {
            if letter == "I" {
                let next = letters[(index + 1)...].first { "AEOUI".contains($0) }
                let front = next == "E" || previous == "E" || previous == "i" || (index + 1 < letters.count && letters[index + 1] == "O")
                previous = front ? "i" : "I"
                output += index == 0 ? "I" : (front ? "i" : "ı")
            } else {
                if "AEOU".contains(letter) { previous = letter }
                output += index == 0 ? String(letter) : String(letter).lowercased(with: turkish)
            }
        }
        return output
    }

    func date(in rows: [TextRow], keys: [String]) -> Suggestion<Date> {
        let year = calendar.component(.year, from: now)
        var best: (date: Date, confidence: Double, rank: Int, box: TextBox)?
        for (index, key) in keys.enumerated() {
            // "19 MAYIS VD" vergi dairesi adıdır, tarih değil.
            if !key.contains("tarih"), key.range(of: #"\bv\.?\s?d\b|vergi"#, options: .regularExpression) != nil { continue }
            for match in Extract.dates(in: key, defaultYear: year) {
                var components = match.components
                // Saat aynı satırda ya da hemen altta
                let time = Extract.time(in: key, excluding: [match.range])
                    ?? (index + 1 < keys.count ? Extract.time(in: keys[index + 1]) : nil)
                components.hour = time?.hour ?? 12
                components.minute = time?.minute ?? 0
                guard let date = calendar.date(from: components),
                      calendar.component(.day, from: date) == match.components.day else { continue }
                let labelled = key.contains("tarih")
                var confidence = labelled ? 0.92 : 0.85
                // Beklenmedik derecede eski/ileri tarih: yine de önerilir ama düşük güvenle (kullanıcı onaylar).
                let plausible = date <= now.addingTimeInterval(86_400) && date >= now.addingTimeInterval(-366 * 86_400)
                if !plausible { confidence = 0.3 }
                // Sıra: etiketli > makul aralıkta > diğerleri. Etiketli ama eski bir tarih, etiketsiz bir
                // ifadeden ("19 Mayıs") daha güvenilirdir.
                let rank = (labelled ? 2 : 0) + (plausible ? 1 : 0)
                if best == nil || rank > best!.rank { best = (date, confidence, rank, rows[index].box) }
            }
        }
        if let best { return Suggestion(best.date, confidence: best.confidence, boxes: [best.box]) }
        return Suggestion(now, confidence: 0.2)
    }

    // MARK: Banka hareket listesi (REQ-C5)

    private static let skipInList = ["bakiye", "kullanilabilir", "limit", "toplam borc", "donem borcu", "asgari"]
    /// Bölüm toplamı başlıkları: "Bekleyen İşlemler 1.720,31 TL", "Asıl Kart Dönem İçi Harcamaları".
    private static let summaryInList = ["bekleyen islem", "donem ici", "harcamalari", "harcamalar toplami", "ekstre", "gelecek donem",
                                        "toplam harcama", "toplam tutar", "islemler toplami"]

    func parseBankList(_ rows: [TextRow]) -> [CapturedDraft] {
        struct Item { var row: Int; var amount: Extract.Amount; var description: String }
        let year = calendar.component(.year, from: now)
        let keys = rows.map(\.key)
        var dates: [Int: Date] = [:]
        var stackedRows: Set<Int> = []
        for (index, key) in keys.enumerated() {
            if var components = Extract.dates(in: key, defaultYear: year).first?.components {
                components.hour = 12
                dates[index] = calendar.date(from: components)
            } else if let stacked = Self.stackedDate(rows, at: index), let date = calendar.date(from: stacked) {
                // Üst üste tarih sütunu: "30" bu satırda, "KAS 2026" altındakinde (mobil bankacılık listeleri).
                dates[index] = date
                stackedRows.insert(index)
            }
        }

        var items: [Item] = []
        // Tutar satırı olup işlem olmayanlar da tarihlere sınırdır (özet, bakiye).
        var amountRows: [Int] = []
        for (index, row) in rows.enumerated() {
            guard let amount = Extract.amounts(in: row.text).last else { continue }
            amountRows.append(index)
            guard !Self.skipInList.contains(where: keys[index].contains) else { continue }
            // Açıklama: tutar ve tarih dışındaki metin; boşsa bir üst satır.
            var description = row.text
            description.removeSubrange(amount.range)
            if dates[index] != nil {
                description = description.replacingOccurrences(of: #"\d{1,2}[./\-]\d{1,2}[./\-]\d{2,4}"#, with: "", options: .regularExpression)
            }
            if stackedRows.contains(index) {
                description = description.replacingOccurrences(of: #"^\s*\d{1,2}\s+"#, with: "", options: .regularExpression)
            }
            description = description.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " -–·|₺$€+"))
            // "Transfer İşlemleri" gibi grup başlığıysa alttaki "Alıcı : Ad Soyad" daha anlamlı.
            if CaptureText.fold(description).hasSuffix("islemleri"), let counterparty = Self.counterparty(rows, after: index) {
                description = counterparty
            }
            if description.filter(\.isLetter).count < 2, index > 0 {
                description = rows[index - 1].text.trimmingCharacters(in: CharacterSet(charactersIn: " -–·|"))
            }
            let key = CaptureText.fold(description)
            guard !Self.summaryInList.contains(where: key.contains), !Self.skipInList.contains(where: key.contains) else { continue }
            items.append(Item(row: index, amount: amount, description: description))
        }

        let dateIsBelow = Self.datesAreBelowItems(items.map(\.row), dates: Array(dates.keys), rows: rows)
        return items.map { item in
            let row = rows[item.row]
            let kind: TransactionKind = item.amount.sign == .plus ? .income : .expense
            let description = Self.withoutCity(item.description)
            let merchantName = MerchantDirectory.lookup(description)?.displayName ?? Self.cleanMerchant(description)
            var draft = CapturedDraft(
                kind: kind,
                amount: Suggestion(item.amount.value, confidence: item.amount.sign == .none ? 0.7 : 0.9, boxes: [row.box]),
                currency: .TRY,
                date: listDate(of: item.row, isBelow: dateIsBelow, dates: dates, amountRows: amountRows, rows: rows),
                merchant: merchantName.isEmpty ? nil : Suggestion(merchantName, confidence: 0.7, boxes: [row.box]),
                categoryKey: nil, vat: nil)
            if kind == .expense { draft.categoryKey = MerchantDirectory.category(forText: description) }
            return draft
        }
    }

    /// Tarih işlemin altında mı (kart hareketleri) yoksa üstünde mi (gün başlığı)? Her tarih en yakın işleme oy verir;
    /// eşitlikte ilk işlemden önce tarih varsa gün başlığıdır.
    private static func datesAreBelowItems(_ items: [Int], dates: [Int], rows: [TextRow]) -> Bool {
        var below = 0, above = 0
        for date in dates where !items.contains(date) {
            let y = rows[date].box.midY
            let upper = items.last { $0 < date }.map { y - rows[$0].box.midY }
            let lower = items.first { $0 > date }.map { rows[$0].box.midY - y }
            switch (upper, lower) {
            case let (up?, low?) where up < low * 0.9: below += 1
            case let (up?, low?) where low < up * 0.9: above += 1
            case (_?, nil): below += 1
            case (nil, _?): above += 1
            default: break
            }
        }
        return below > above
    }

    private func listDate(of row: Int, isBelow: Bool, dates: [Int: Date], amountRows: [Int], rows: [TextRow]) -> Suggestion<Date> {
        if let own = dates[row] { return Suggestion(own, confidence: 0.85, boxes: [rows[row].box]) }
        let before = dates.keys.filter { $0 < row }.max()
        if isBelow {
            let limit = amountRows.first { $0 > row } ?? rows.count
            if let own = dates.keys.filter({ $0 > row && $0 < limit }).min(), let date = dates[own] {
                return Suggestion(date, confidence: 0.85, boxes: [rows[own].box])
            }
            // Ekranın altında kesilmiş: tarihi görünmüyor. Üstteki işlemin tarihi yalnız bir tahmindir.
            return Suggestion(before.flatMap { dates[$0] } ?? now, confidence: 0.3)
        }
        if let before, let date = dates[before] { return Suggestion(date, confidence: 0.85, boxes: [rows[before].box]) }
        return Suggestion(now, confidence: 0.2)
    }

    /// Kart hareketinin sonundaki şehir ve ülke kodu: "… ESKISEHIR TR". Yalnız ülke kodu varken atılır.
    static func withoutCity(_ description: String) -> String {
        var words = description.split(separator: " ").map(String.init)
        guard words.count >= 2, words.last == "TR" || words.last == "TUR" else { return description }
        words.removeLast()
        if words.count >= 2, Self.cities.contains(CaptureText.fold(words[words.count - 1])) { words.removeLast() }
        return words.joined(separator: " ")
    }

    private static let cities: Set<String> = [
        "adana", "adiyaman", "afyonkarahisar", "afyon", "agri", "aksaray", "amasya", "ankara", "antalya", "ardahan", "artvin", "aydin",
        "balikesir", "bartin", "batman", "bayburt", "bilecik", "bingol", "bitlis", "bolu", "burdur", "bursa", "canakkale", "cankiri",
        "corum", "denizli", "diyarbakir", "duzce", "edirne", "elazig", "erzincan", "erzurum", "eskisehir", "gaziantep", "giresun",
        "gumushane", "hakkari", "hatay", "igdir", "isparta", "istanbul", "izmir", "kahramanmaras", "karabuk", "karaman", "kars",
        "kastamonu", "kayseri", "kilis", "kirikkale", "kirklareli", "kirsehir", "kocaeli", "konya", "kutahya", "malatya", "manisa",
        "mardin", "mersin", "mugla", "mus", "nevsehir", "nigde", "ordu", "osmaniye", "rize", "sakarya", "samsun", "sanliurfa", "siirt",
        "sinop", "sirnak", "sivas", "tekirdag", "tokat", "trabzon", "tunceli", "usak", "van", "yalova", "yozgat", "zonguldak",
    ]

    /// `index` satırı bir günle başlıyor ve sonraki iki satırdan biri "KAS 2026" gibi ay + yılla
    /// başlıyorsa o tarih (saat öğlen). Satırın kendi tarihi varsa çağrılmaz.
    static func stackedDate(_ rows: [TextRow], at index: Int) -> DateComponents? {
        let key = rows[index].key
        guard let dayRange = key.range(of: #"^\d{1,2}(?=\s)"#, options: .regularExpression),
              let day = Int(key[dayRange]), (1...31).contains(day) else { return nil }
        for next in rows.dropFirst(index + 1).prefix(2) {
            let nextKey = next.key
            guard let range = nextKey.range(of: #"^[a-z]{3,8}\.?\s+\d{4}"#, options: .regularExpression) else { continue }
            let parts = nextKey[range].split(whereSeparator: { $0 == " " || $0 == "." })
            guard parts.count >= 2, let month = Extract.monthNames[String(parts[0])], let year = Int(parts[parts.count - 1]) else { continue }
            return DateComponents(year: year, month: month, day: day, hour: 12)
        }
        return nil
    }

    /// Hareketin altındaki ayrıntı satırlarında (bir sonraki tutarlı satıra dek) "Alıcı : Ad Soyad".
    static func counterparty(_ rows: [TextRow], after index: Int) -> String? {
        for next in rows.dropFirst(index + 1).prefix(3) {
            if !Extract.amounts(in: next.text).isEmpty { return nil }
            let text = next.text
            guard let marker = text.range(of: #"(?i)(alıcı|alici|gönderen|gonderen)\s*:\s*"#, options: .regularExpression) else { continue }
            // Ad iki-üç sözcük; ardından gelen banka adı vb. atılır.
            let words = text[marker.upperBound...].split(separator: " ").prefix(3)
            let name = words.prefix { word in
                let folded = CaptureText.fold(String(word))
                return !["yapi", "ve", "kredi", "bankasi", "banka", "a.s.", "sorgu", "no:"].contains(folded)
            }.joined(separator: " ")
            return name.filter(\.isLetter).count >= 2 ? name : nil
        }
        return nil
    }

    // MARK: Bildirim / SMS

    private static let merchantPatterns = [
        #"([\p{L}\p{N}][\p{L}\p{N} .&'\-]{1,40}?)\s+(?:isyerinde|isyerinden|uye isyerinde)"#,
        #"(?:isyeri|uye isyeri)\s*:?\s*([\p{L}\p{N}][\p{L}\p{N} .&'\-]{1,40})"#,
    ]

    func parseNotification(_ rows: [TextRow]) -> CapturedDraft? {
        let text = rows.map(\.text).joined(separator: " ")
        let folded = CaptureText.fold(text)
        guard let amount = Extract.amounts(in: text).first else { return nil }
        var merchant: Suggestion<String>?
        for pattern in Self.merchantPatterns {
            if let range = folded.range(of: pattern, options: .regularExpression),
               let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: folded, range: NSRange(range, in: folded)),
               let group = Range(match.range(at: 1), in: folded) {
                // Katlanmış metindeki konumu özgün metne taşı (harf sayısı aynı kalır).
                var name = text.count == folded.count
                    ? String(text[text.index(text.startIndex, offsetBy: folded.distance(from: folded.startIndex, to: group.lowerBound))..<text.index(text.startIndex, offsetBy: folded.distance(from: folded.startIndex, to: group.upperBound))])
                    : String(folded[group])
                // "13:05 tarihinde A101 …" → "A101 …"
                if let marker = CaptureText.fold(name).range(of: "tarihinde ") {
                    let offset = CaptureText.fold(name).distance(from: CaptureText.fold(name).startIndex, to: marker.upperBound)
                    name = String(name.dropFirst(offset))
                }
                let display = MerchantDirectory.lookup(name)?.displayName ?? Self.cleanMerchant(name.trimmingCharacters(in: .whitespaces))
                merchant = Suggestion(display, confidence: 0.75, boxes: rows.map(\.box))
                break
            }
        }
        let keys = rows.map(\.key)
        let kind: TransactionKind = folded.contains("hesabiniza") && folded.contains("yatirildi") ? .income : .expense
        var draft = CapturedDraft(kind: kind, amount: Suggestion(amount.value, confidence: 0.85, boxes: rows.map(\.box)),
                                  currency: currency(in: keys), date: date(in: rows, keys: keys), merchant: merchant,
                                  categoryKey: nil, vat: nil)
        if let merchant { draft.categoryKey = MerchantDirectory.category(forText: merchant.value) }
        return draft
    }
}

extension CapturedDraft {
    /// Satıcıdan, o yoksa fişteki anahtar kelimelerden kategori.
    func withCategory(from rows: [TextRow]) -> CapturedDraft {
        var copy = self
        if let merchant, let key = MerchantDirectory.category(forText: merchant.value) {
            copy.categoryKey = key
        } else {
            copy.categoryKey = rows.lazy.compactMap { MerchantDirectory.category(forText: $0.text) }.first
        }
        return copy
    }
}

/// Olası mükerrer kayıt (REQ-C6): aynı tutar, ±1 gün, benzer satıcı.
public enum DuplicateCheck {
    public static func isLikelyDuplicate(amount: Decimal, date: Date, merchant: String?,
                                         existing: LedgerEntry, calendar: Calendar) -> Bool {
        guard abs(existing.amount.amount - amount) < Decimal(string: "0.01")! else { return false }
        let days = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: existing.date),
                                               to: calendar.startOfDay(for: date)).day ?? 99)
        guard days <= 1 else { return false }
        guard let merchant, let other = existing.merchant else { return true }
        return similarity(MerchantKey.normalize(merchant), MerchantKey.normalize(other)) > 0.8
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        guard !a.isEmpty || !b.isEmpty else { return 1 }
        if a.hasPrefix(b) || b.hasPrefix(a) { return 1 }
        let distance = CaptureText.distance(a, b)
        return 1 - Double(distance) / Double(max(a.count, b.count))
    }
}

/// Aynı görüntünün iki okumasından hangisi daha anlaşılır (bütün fotoğraf / bulunup büyütülen fiş).
extension CaptureParser {
    /// Banka listesi ve bildirim ekranları kırpılmaz. Toplamı emin okunmuş fişte de ikinci okumaya gerek yok.
    public static func needsCloserLook(_ lines: [TextLine]) -> Bool {
        let result = CaptureParser().parse(lines)
        switch result.kind {
        case .bankList, .notification: return false
        case .receipt, .unknown: return (result.drafts.first?.amount?.confidence ?? 0) < 0.9
        }
    }

    public static func isBetter(_ lines: [TextLine], than other: [TextLine]) -> Bool { score(lines) > score(other) }

    private static func score(_ lines: [TextLine]) -> Double {
        let result = CaptureParser().parse(lines)
        guard let draft = result.drafts.first else { return 0 }
        // Tutar en önemlisi; satır sayısı yalnız eşitlikte karar verir.
        // Linux derleyicisi tek ifadede tür çıkarımında zaman aşımına düşüyordu; adımlara bölündü.
        let amount: Double = (draft.amount?.confidence ?? 0) * 3
        let merchant: Double = draft.merchant?.confidence ?? 0
        let date: Double = draft.date.confidence * 0.5
        let size: Double = min(Double(lines.count), 100) / 1000
        return amount + merchant + date + size
    }
}
