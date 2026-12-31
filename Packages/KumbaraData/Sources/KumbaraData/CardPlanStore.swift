import Foundation
import KumbaraCore
import SwiftData

/// Kart ödeme planının verisi (REQ-L10, specs/08 §3.3).
@MainActor
public struct CardPlanStore {
    public let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public struct Result {
        public var plan: CardPaymentPlan
        /// Kesim günü girilmemiş kartlar: ödeme günü bilinmediğinden planda yoklar.
        public var missingStatementDay: [LedgerAccount]
    }

    /// Son planlı taksite, taksit yoksa üç ay sonrasına kadar.
    public func load(now: Date = .now, calendar: Calendar = .current) throws -> Result {
        let cards = try context.fetch(FetchDescriptor<LedgerAccount>(sortBy: [SortDescriptor(\.sortIndex)]))
            .filter { $0.kind == .card && !$0.isArchived }
        let start = calendar.startOfDay(for: now)
        let threeMonths = calendar.date(byAdding: .month, value: 3, to: start) ?? start
        let through = cards.flatMap { $0.transactions ?? [] }.filter { $0.status == .planned }.map(\.date)
            .reduce(threeMonths) { max($0, $1) }
        // Son dönem `through`dan sonra kapanır; o dönemin tekrarları da tam sayılsın.
        let chargesThrough = calendar.date(byAdding: .month, value: 1, to: through) ?? through

        let recurring = RecurringStore(context: context)
        let rules = try recurring.rules().filter { !$0.isPaused && $0.kind == .expense && $0.account?.kind == .card }
        // Vadesi gelmiş ama onaylanmamış tekrar da karttan geçecek.
        let drafts = try recurring.pendingDrafts().filter { $0.recurrenceID != nil && $0.kind == .expense }

        let plan = CardPaymentPlan(cards: cards.compactMap { card in
            guard let statementDay = card.statementDay else { return nil }
            var charges = drafts.filter { $0.account?.id == card.id }
                .map { CardPaymentPlan.Card.Charge(date: $0.date, amount: $0.amount.amount) }
            for rule in rules where rule.account?.id == card.id {
                guard let schedule = rule.schedule else { continue }
                charges += PaymentCalendar.recurring(id: rule.id, title: "", amount: rule.amount, isIncome: false,
                                                     schedule: schedule, lastDue: rule.lastDue, from: start, through: chargesThrough,
                                                     calendar: calendar)
                    .map { CardPaymentPlan.Card.Charge(date: $0.date, amount: $0.amount) }
            }
            return CardPaymentPlan.Card(
                id: card.id, name: card.name, currency: card.currency, statementDay: statementDay, dueDay: card.paymentDueDay,
                entries: (card.transactions ?? []).map(\.entry) + (card.incomingTransfers ?? []).map(\.entry),
                recurring: charges)
        }, now: now, through: through, calendar: calendar)
        return Result(plan: plan, missingStatementDay: cards.filter { $0.statementDay == nil })
    }
}
