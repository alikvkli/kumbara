import Foundation

/// Bir kartın bir son ödeme gününde ödenecek tutarı (specs/08 §3.3).
public struct CardBill: Hashable, Sendable, Identifiable {
    public enum Phase: Hashable, Sendable {
        /// Ekstre kesildi, tutar belli.
        case closed
        /// Dönem sürüyor; yeni harcamayla artar.
        case open
        /// Dönem başlamadı; yalnız şimdiden bilinenler.
        case future
    }

    public var cardID: UUID
    public var name: String
    public var closing: Date
    public var due: Date
    public var phase: Phase
    /// Kesinleşmiş harcama (yapılan ödeme düşülmüş).
    public var spent: Decimal
    /// Tarihi gelecek taksitler.
    public var installments: Decimal
    /// Karttan geçecek tekrarlayan ödemeler.
    public var recurring: Decimal
    public var currency: CurrencyCode

    public var id: String { "\(cardID.uuidString):\(closing.timeIntervalSince1970)" }
    public var amount: Decimal { spent + installments + recurring }
}

/// "Hangi karta, hangi ay, ne kadar?" (REQ-L10, specs/08 §3.3). Kayıt oluşturmaz; yeni harcama varsaymaz.
public struct CardPaymentPlan: Hashable, Sendable {
    public struct Card: Sendable {
        /// Tekrarlayan bir ödemenin karttan geçeceği gün ve tutar.
        public struct Charge: Hashable, Sendable {
            public var date: Date
            public var amount: Decimal
            public init(date: Date, amount: Decimal) {
                self.date = date
                self.amount = amount
            }
        }

        public var id: UUID
        public var name: String
        public var currency: CurrencyCode
        public var statementDay: Int
        public var dueDay: Int?
        public var entries: [LedgerEntry]
        public var recurring: [Charge]

        public init(id: UUID, name: String, currency: CurrencyCode, statementDay: Int, dueDay: Int?,
                    entries: [LedgerEntry], recurring: [Charge] = []) {
            self.id = id
            self.name = name
            self.currency = currency
            self.statementDay = statementDay
            self.dueDay = dueDay
            self.entries = entries
            self.recurring = recurring
        }
    }

    /// Bir ayda ödenecekler, son ödeme gününe göre.
    public struct Month: Hashable, Sendable, Identifiable {
        public var month: LedgerMonth
        public var bills: [CardBill]
        public var id: LedgerMonth { month }

        /// Yalnız `currency` cinsinden kartlar; farklı para birimleri toplanmaz.
        public func total(in currency: CurrencyCode = .TRY) -> Decimal {
            bills.filter { $0.currency == currency }.reduce(0) { $0 + $1.amount }
        }
    }

    /// Ödemesi olan aylar, sırayla.
    public var months: [Month]

    public init(cards: [Card], now: Date, through: Date, calendar: Calendar) {
        let thisMonth = LedgerMonth(containing: now, calendar: calendar)
        let bills = cards.flatMap { Self.bills(for: $0, now: now, through: through, calendar: calendar) }
        // Günü geçmiş borç hâlâ ödenecek: bu ayın altında durur.
        months = Dictionary(grouping: bills) { max(LedgerMonth(containing: $0.due, calendar: calendar), thisMonth) }
            .map { Month(month: $0.key, bills: $0.value.sorted { ($0.due, $0.name, $0.id) < ($1.due, $1.name, $1.id) }) }
            .sorted { $0.month < $1.month }
    }

    /// Bu tarihli harcamanın ödeneceği ay: ekstresinin son ödeme günü. Kesim günü bilinmiyorsa kendi ayı.
    public static func paymentMonth(of date: Date, statementDay: Int?, dueDay: Int?, calendar: Calendar) -> LedgerMonth {
        guard let statementDay else { return LedgerMonth(containing: date, calendar: calendar) }
        let period = StatementPeriod.containing(date, statementDay: statementDay, dueDay: dueDay, calendar: calendar)
        return LedgerMonth(containing: period.due, calendar: calendar)
    }

    /// Kesilmiş ekstre, süren dönem ve `through`a kadar kapanacak dönemler; tutarı sıfır olanlar yok.
    static func bills(for card: Card, now: Date, through: Date, calendar: Calendar) -> [CardBill] {
        let statement = CardStatement(entries: card.entries, cardID: card.id, currency: card.currency,
                                      statementDay: card.statementDay, dueDay: card.dueDay, now: now, calendar: calendar)
        let planned = card.entries.filter { $0.status == .planned && $0.accountID == card.id && $0.kind == .expense }

        func bill(_ period: StatementPeriod, _ phase: CardBill.Phase, spent: Decimal) -> CardBill {
            let expected = phase != .closed
            return CardBill(
                cardID: card.id, name: card.name, closing: period.closing, due: period.due, phase: phase, spent: spent,
                installments: !expected ? 0 : planned.filter { period.contains($0.date, calendar: calendar) }
                    .reduce(0) { $0 + $1.amount.amount },
                recurring: !expected ? 0 : card.recurring.filter { period.contains($0.date, calendar: calendar) }
                    .reduce(0) { $0 + $1.amount },
                currency: card.currency)
        }

        var result = [bill(statement.last, .closed, spent: statement.remainingDue.amount),
                      bill(statement.current, .open, spent: statement.currentDue.amount)]
        var period = statement.current
        while let day = calendar.date(byAdding: .day, value: 1, to: period.closing), day <= through {
            period = StatementPeriod.containing(day, statementDay: card.statementDay, dueDay: card.dueDay, calendar: calendar)
            result.append(bill(period, .future, spent: 0))
        }
        return result.filter { $0.amount > 0 }
    }
}
