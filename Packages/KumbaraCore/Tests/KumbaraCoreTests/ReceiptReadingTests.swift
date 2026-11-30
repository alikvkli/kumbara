import Foundation
import Testing
@testable import KumbaraCore

/// 29 Kasım 2026'da bir kullanıcının e-Arşiv market fişinde görülen hatalar. Düzen aynı, veriler uydurma.
@Suite("Fiş okuma: e-Arşiv market fişi")
struct ReceiptReadingTests {
    private let rows: [(String, String?)] = [
        ("E-Arsiv Fatura", nil), ("BIM BIRLESIK MAGAZALAR A.S.", nil), ("LALE MAH. GUL CAD. NO: 1/A", nil),
        ("29.11.2026 16:47", "Sira No : 12"), ("0.845 kg X 69.00", nil), ("SALATALIK %1.", "*58.31"),
        ("ALISVERIS POSETI %20", "*1.00"), ("YOGURT 3 KG %1.", "*145.00"), ("MANTAR 350 G %1.", "*207.00"),
        ("TOPLAM KDV", "*4.23"), ("Odenecek KDV Dahil Tutar", "*411.31"), ("Banka Kredi Karti (1)", "*411.31"),
        ("ORNEK BANK", nil), ("T:X1 111111******2222", nil), ("29.11.2026 16:48", nil),
        ("KDV   MATRAH", "KDV TUTAR   KDV DAHIL"), ("%1. 406.25", "*4.06   *410.31"), ("%20 0.83", "*0.17   *1.00"),
    ]
    private var parser: CaptureParser {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return CaptureParser(calendar: calendar, now: Date(timeIntervalSince1970: 1_795_972_000))
    }

    private func lines(replacing changes: [String: (String, String?)] = [:]) -> [TextLine] {
        rows.enumerated().flatMap { index, row -> [TextLine] in
            let current: (String, String?)
            if let change = changes[row.0] {
                if change.0.isEmpty { return [] }
                current = change
            } else { current = row }
            let y = 0.05 + Double(index) * 0.045
            var result = [TextLine(text: current.0, box: TextBox(x: 0.05, y: y, width: 0.5, height: 0.03))]
            if let right = current.1 { result.append(TextLine(text: right, box: TextBox(x: 0.6, y: y, width: 0.3, height: 0.03))) }
            return result
        }
    }

    private func draft(_ lines: [TextLine]) throws -> CapturedDraft { try #require(parser.parse(lines).drafts.first) }
    private let total = Decimal(string: "411.31")!

    @Test("Ödenecek KDV Dahil Tutar toplamdır; satıcı, KDV ve kartla ödeme okunur")
    func complete() throws {
        let draft = try draft(lines())
        #expect(draft.amount?.value == total)
        #expect((draft.amount?.confidence ?? 0) >= 0.95)
        #expect(draft.merchant?.value == "BİM")
        #expect(draft.vat == Decimal(string: "4.23"))
        #expect(draft.payment == .card)
    }

    @Test("Toplam satırı okunamazsa ödeme satırı, o da yoksa KDV dökümünün toplamı (410,31 değil)")
    func fallbacks() throws {
        let withoutTotal = try draft(lines(replacing: ["Odenecek KDV Dahil Tutar": ("", nil)]))
        #expect(withoutTotal.amount?.value == total)
        #expect(withoutTotal.amount?.isLowConfidence == false)
        let onlyTable = try draft(lines(replacing: ["Odenecek KDV Dahil Tutar": ("", nil), "Banka Kredi Karti (1)": ("", nil)]))
        #expect(onlyTable.amount?.value == total)
        #expect(onlyTable.amount?.isLowConfidence == true)
    }

    @Test("Toplamın rakamı yanlış okunursa ödeme ve KDV dökümü düzeltir")
    func misreadTotal() throws {
        let draft = try draft(lines(replacing: ["Odenecek KDV Dahil Tutar": ("Odenecek KDV Dahil Tutar", "*411.81")]))
        #expect(draft.amount?.value == total)
    }

    @Test("Satıcı adı bir-iki harf yanlış okunsa da tanınır")
    func fuzzyMerchant() throws {
        let draft = try draft(lines(replacing: ["BIM BIRLESIK MAGAZALAR A.S.": ("BIN BIRLESIK MEGAZALAR A.S", nil)]))
        #expect(draft.merchant?.value == "BİM")
        #expect(MerchantDirectory.fuzzyLookup("BIRLIK MARKET") == nil)
        #expect(MerchantDirectory.fuzzyLookup("BIN BIR CESIT") == nil)
        #expect(CaptureParser.cleanMerchant("BIRLESIK SEBZE") == "Birlesik Sebze")
        #expect(CaptureParser.cleanMerchant("IŞIK ECZANESİ") == "Işık Eczanesi")
    }

    @Test("Canlı tarayıcının blokları satırlara bölünür; aynı sonuç çıkar")
    func liveBlocks() throws {
        let all = lines()
        func block(_ range: Range<Int>) -> [TextLine] {
            let y = 0.05 + Double(range.lowerBound) * 0.045
            let text = range.map { [rows[$0].0, rows[$0].1].compactMap { $0 }.joined(separator: " ") }.joined(separator: "\n")
            return TextLine.lines(inBlock: text, box: TextBox(x: 0.05, y: y, width: 0.85, height: Double(range.count) * 0.045))
        }
        let blocks = block(0..<5) + block(5..<12) + block(12..<18)
        #expect(try draft(blocks).amount?.value == total)
        #expect(parser.parse(blocks).rows.count == parser.parse(all).rows.count)

        // Yalnız üst ve alt blok okunmuş (kullanıcının ekranı): yanlış tutar "bulundu" denmemeli.
        var guide = LiveScanGuide(requiredFrames: 1, parser: parser)
        #expect(guide.observe(block(0..<5) + block(12..<18)) == .searching)
        #expect(guide.observe(blocks) == .found(total))
    }

    @Test("Nakit: para üstü varsa verilen para toplam sayılmaz")
    func cash() throws {
        let rows = ["ORNEK BAKKAL", "EKMEK *15,00", "SUT *42,00", "NAKIT *100,00", "PARA USTU *43,00", "KDV *0,57"]
        let lines = rows.enumerated().map { TextLine(text: $1, box: TextBox(x: 0.1, y: 0.1 + Double($0) * 0.08, width: 0.8, height: 0.05)) }
        let draft = try draft(lines)
        #expect(draft.payment == .cash)
        #expect(draft.amount?.isLowConfidence == true)
    }
}

/// Kart hareketleri ekranı: tarih işlemin altında, bölüm toplamları üstte. Düzen gerçek, veriler uydurma.
@Suite("Hesap hareketi okuma")
struct CardActivityTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return calendar
    }
    private let now = Date(timeIntervalSince1970: 1_795_972_000)

    private func line(_ text: String, _ x: Double, _ y: Double) -> TextLine {
        TextLine(text: text, box: TextBox(x: x, y: y, width: 0.3, height: 0.018))
    }
    private func item(_ name: String, _ amount: String, _ date: String?, at y: Double) -> [TextLine] {
        [line(name, 0.03, y), line("ESKISEHIR TR", 0.5, y), line(amount + " TL", 0.78, y)] + (date.map { [line($0, 0.03, y + 0.03)] } ?? [])
    }
    private func parse(_ lines: [TextLine]) -> [CapturedDraft] { CaptureParser(calendar: calendar, now: now).parse(lines).drafts }
    private func days(_ drafts: [CapturedDraft]) -> [Int] { drafts.map { calendar.component(.day, from: $0.date.value) } }

    private var header: [TextLine] { [line("Bekleyen İşlemler", 0.2, 0.2), line("1.310,00 TL", 0.2, 0.235)] }

    @Test("Tarih altta: her işlem kendi tarihini alır, bölüm toplamı işlem sayılmaz")
    func dateBelow() {
        let drafts = parse(header + item("TOPLU TASIMA UCRETI", "42,00", "29 Kasım 2026", at: 0.35)
            + item("ORNEK PASTA FIRIN", "365,00", "29 Kasım 2026", at: 0.48) + item("TOPLU TASIMA UCRETI", "42,00", "28 Kasım 2026", at: 0.61)
            + item("105-ORNEK-KIOSK", "650,00", "27 Kasım 2026", at: 0.74)
            + [line("Asıl Kart Dönem İçi Harcamaları", 0.2, 0.85), line("4.230,67 TL", 0.2, 0.885)])
        #expect(drafts.map { $0.amount?.value } == [42, 365, 42, 650])
        #expect(days(drafts) == [29, 29, 28, 27])
        #expect(drafts.allSatisfy { !$0.date.isLowConfidence })
        #expect(drafts.map { $0.merchant?.value } == ["Toplu Tasıma Ucreti", "Ornek Pasta Fırın", "Toplu Tasıma Ucreti", "105-Ornek-Kiosk"])
        #expect(drafts[0].categoryKey == "transport.public")
    }

    @Test("Ekranın altında tarihi kesilen işlem düşük güvenle gelir")
    func cutOffDate() {
        let drafts = parse(header + item("A MARKET", "42,00", "29 Kasım 2026", at: 0.5) + item("B MARKET", "365,00", "28 Kasım 2026", at: 0.7)
            + item("C MARKET", "42,00", nil, at: 0.95))
        #expect(days(drafts) == [29, 28, 28])
        #expect(drafts.map(\.date.isLowConfidence) == [false, false, true])
    }

    @Test("Gün başlıklı liste eskisi gibi: başlık altındaki işlemlerin hepsi o gün")
    func dayHeaders() {
        let drafts = parse([line("28 Kasım 2026", 0.05, 0.1)] + item("A MARKET", "-42,00", nil, at: 0.14) + item("B MARKET", "-65,00", nil, at: 0.18)
            + [line("27 Kasım 2026", 0.05, 0.24)] + item("C MARKET", "-10,00", nil, at: 0.28))
        #expect(days(drafts) == [28, 28, 27])
    }

    @Test("Şehir yalnız ülke koduyla birlikte atılır")
    func city() {
        #expect(CaptureParser.withoutCity("KERVAN FIRIN ESKISEHIR TR") == "KERVAN FIRIN")
        #expect(CaptureParser.withoutCity("KERVAN FIRIN TR") == "KERVAN FIRIN")
        #expect(CaptureParser.withoutCity("ANKARA SIMIT") == "ANKARA SIMIT")
        #expect(CaptureParser.withoutCity("ANKARA TR") == "ANKARA")
    }
}
