import Foundation
import Testing
@testable import KumbaraCore

@Suite("Kart ödeme planı (specs/08 §3.3)")
struct CardPaymentPlanTests {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return c
    }()
    func d(_ y: Int, _ m: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: day, hour: 12))! }
    func e(_ amount: Decimal, _ date: Date, card: UUID, kind: TransactionKind = .expense, status: TransactionStatus = .posted) -> LedgerEntry {
        LedgerEntry(date: date, amount: Money(amount, .TRY), kind: kind, status: status,
                    accountID: kind == .transfer ? nil : card, toAccountID: kind == .transfer ? card : nil)
    }

    @Test("AC-L10-1: iki kart, ay ay; kesilmiş ekstre, süren dönem, taksit ve tekrar ayrı")
    func twoCards() throws {
        let a = UUID(), b = UUID()
        let cards = [
            CardPaymentPlan.Card(id: a, name: "A", currency: .TRY, statementDay: 15, dueDay: 25, entries: [
                e(3_000, d(2026, 12, 10), card: a), e(400, d(2026, 12, 18), card: a),
                e(500, d(2027, 1, 10), card: a, status: .planned), e(500, d(2027, 2, 10), card: a, status: .planned),
            ], recurring: [.init(date: d(2027, 1, 5), amount: 200), .init(date: d(2027, 2, 5), amount: 200)]),
            CardPaymentPlan.Card(id: b, name: "B", currency: .TRY, statementDay: 28, dueDay: 7, entries: [
                e(1_000, d(2026, 12, 20), card: b),
            ]),
        ]
        let plan = CardPaymentPlan(cards: cards, now: d(2026, 12, 20), through: d(2027, 3, 20), calendar: calendar)
        #expect(plan.months.map(\.month) == [LedgerMonth(year: 2026, month: 12), LedgerMonth(year: 2027, month: 1), LedgerMonth(year: 2027, month: 2)])
        #expect(plan.months.map { $0.total() } == [3_000, 2_100, 700])
        #expect(plan.months[0].bills.map(\.phase) == [.closed])
        #expect(plan.months[1].bills.map(\.name) == ["B", "A"])  // 7 Ocak, 25 Ocak
        let open = try #require(plan.months[1].bills.last)
        #expect(open.phase == .open && open.spent == 400 && open.installments == 500 && open.recurring == 200)
        #expect(plan.months[2].bills.map(\.phase) == [.future])
    }

    @Test("Taksidin ödeme ayı planla aynı: ekstresinin son ödeme günü; kesim günü yoksa kendi ayı")
    func paymentMonth() {
        func month(_ date: Date, _ statementDay: Int?, _ dueDay: Int?) -> LedgerMonth {
            CardPaymentPlan.paymentMonth(of: date, statementDay: statementDay, dueDay: dueDay, calendar: calendar)
        }
        #expect(month(d(2027, 1, 15), 15, 25) == LedgerMonth(year: 2027, month: 1))
        #expect(month(d(2027, 1, 16), 15, 25) == LedgerMonth(year: 2027, month: 2))
        // Kesim 22, son ödeme ayın 1'i: Ocak taksidi Şubat'ta, 23 Aralık'tan sonraki Aralık taksidi de Şubat'ta ödenir.
        #expect(month(d(2027, 1, 10), 22, 1) == LedgerMonth(year: 2027, month: 2))
        #expect(month(d(2026, 12, 23), 22, 1) == LedgerMonth(year: 2027, month: 2))
        #expect(month(d(2027, 1, 16), nil, 25) == LedgerMonth(year: 2027, month: 1))

        let card = UUID()
        let plan = CardPaymentPlan(cards: [.init(id: card, name: "A", currency: .TRY, statementDay: 22, dueDay: 1, entries: [
            e(500, d(2027, 1, 10), card: card, status: .planned), e(500, d(2027, 2, 10), card: card, status: .planned),
        ])], now: d(2026, 12, 31), through: d(2027, 3, 31), calendar: calendar)
        #expect(plan.months.map(\.month) == [month(d(2027, 1, 10), 22, 1), month(d(2027, 2, 10), 22, 1)])
    }

    @Test("Günü geçmiş borç bu ayda kalır; ekstreden fazla ödenen tutar süren dönemden düşer")
    func overdueAndPrepaid() {
        let a = UUID()
        func plan(paid: Decimal) -> CardPaymentPlan {
            CardPaymentPlan(cards: [.init(id: a, name: "A", currency: .TRY, statementDay: 15, dueDay: 25, entries: [
                e(1_000, d(2026, 12, 10), card: a), e(600, d(2026, 12, 20), card: a), e(paid, d(2026, 12, 22), card: a, kind: .transfer),
            ])], now: d(2027, 1, 3), through: d(2027, 3, 1), calendar: calendar)
        }
        let partial = plan(paid: 400)
        #expect(partial.months.map(\.month) == [LedgerMonth(year: 2027, month: 1)])
        #expect(partial.months[0].bills.map(\.amount) == [600, 600])
        #expect(plan(paid: 1_250).months[0].bills.map(\.amount) == [350])
        #expect(plan(paid: 1_600).months.isEmpty)
    }

    @Test("Farklı para birimi listede durur, TL toplamına girmez")
    func currencies() {
        let a = UUID()
        let entry = LedgerEntry(date: d(2026, 12, 18), amount: Money(50, .USD), kind: .expense, accountID: a)
        let plan = CardPaymentPlan(cards: [.init(id: a, name: "USD", currency: .USD, statementDay: 15, dueDay: nil, entries: [entry])],
                                   now: d(2026, 12, 20), through: d(2027, 1, 20), calendar: calendar)
        #expect(plan.months.first?.bills.count == 1)
        #expect(plan.months.first?.total() == 0 && plan.months.first?.total(in: .USD) == 50)
    }
}
