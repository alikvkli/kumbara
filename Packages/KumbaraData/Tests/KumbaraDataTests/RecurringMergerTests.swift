import Foundation
import KumbaraCore
import SwiftData
import Testing
@testable import KumbaraData

@Suite("Tekrarlayan kayıtların birleşmesi (specs/09 §1.2)")
@MainActor
struct RecurringMergerTests {
    private let containers = ContainerBag()
    private let rule = UUID()
    private let due = Date(timeIntervalSince1970: 1_793_480_400)

    private func context() throws -> ModelContext {
        let context = try containers.make()
        try LedgerSeeder.seedIfNeeded(context, locale: Locale(identifier: "tr_TR"))
        return context
    }

    @discardableResult
    private func make(_ context: ModelContext, device: Double, amount: Decimal = 18_000, status: TransactionStatus = .draft,
                      due: Date? = nil, edited: Bool = false) throws -> LedgerTransaction {
        let transaction = LedgerTransaction(date: self.due.addingTimeInterval(43_200), amount: Money(amount, .TRY),
                                            kind: .expense, status: status, origin: .recurring)
        context.insert(transaction)
        transaction.account = try LedgerStore(context: context).activeAccounts().first
        transaction.recurrenceID = rule
        transaction.dueDay = due ?? self.due
        transaction.createdAt = self.due.addingTimeInterval(device)
        transaction.updatedAt = transaction.createdAt.addingTimeInterval(edited ? 600 : 0)
        try context.save()
        return transaction
    }

    private func all(_ context: ModelContext) throws -> [LedgerTransaction] {
        try context.fetch(FetchDescriptor<LedgerTransaction>())
    }

    @Test("Her durum birleşiminde en eski kayıt kalır, onay ve tutar taşınır (AC-X2-2)", arguments: [
        (TransactionStatus.draft, TransactionStatus.draft), (.posted, .draft), (.draft, .posted), (.posted, .posted),
    ])
    func keepsOldest(first: TransactionStatus, second: TransactionStatus) throws {
        let context = try context()
        let kept = try make(context, device: 10, status: first)
        try make(context, device: 20, status: second)
        for _ in 0..<2 {
            try RecurringMerger.merge(context)
            #expect(try all(context).map(\.id) == [kept.id])
            #expect(kept.status == (first == .posted || second == .posted ? .posted : .draft))
            let expected: Decimal = kept.status == .posted ? -18_000 : 0
            #expect(kept.account?.balance.amount == expected)
        }
    }

    @Test("Biri taslakken silip öteki onaylarken birleştirse de aynı kayıt kalır: ödeme kaybolmaz")
    func concurrentDecisions() throws {
        // A cihazı: ikisi de taslak. B cihazı: yenisi onaylanmış. İkisi de eskisini tutmalı.
        for status in [TransactionStatus.draft, .posted] {
            let context = try context()
            let older = try make(context, device: 10)
            try make(context, device: 20, amount: 19_000, status: status)
            try RecurringMerger.merge(context)
            #expect(try all(context).map(\.id) == [older.id])
            #expect(older.amount.amount == (status == .posted ? 19_000 : 18_000))
        }
    }

    @Test("Düzenlenmiş taslağın tutarı kalana taşınır")
    func editedDraft() throws {
        let context = try context()
        let kept = try make(context, device: 10)
        try make(context, device: 20, amount: 20_000, edited: true)
        try RecurringMerger.merge(context)
        #expect(try all(context).count == 1)
        #expect(kept.amount.amount == 20_000)
    }

    @Test("İkisi de onaylı ve farklıysa ikisi de kalır")
    func differentPosted() throws {
        let context = try context()
        try make(context, device: 10, status: .posted)
        try make(context, device: 20, amount: 19_000, status: .posted)
        try RecurringMerger.merge(context)
        #expect(try all(context).count == 2)
    }

    @Test("Başka vade, başka kural ve elle girilen kayıt etkilenmez; saat dilimi farkı etkiler")
    func grouping() throws {
        let context = try context()
        try make(context, device: 10)
        try make(context, device: 20, due: due.addingTimeInterval(7 * 86_400))
        try make(context, device: 30).recurrenceID = UUID()
        try make(context, device: 40).recurrenceID = nil
        try RecurringMerger.merge(context)
        #expect(try all(context).count == 4)
        // Aynı gün, Berlin saatiyle üretilmiş.
        try make(context, device: 50, due: due.addingTimeInterval(2 * 3_600))
        try RecurringMerger.merge(context)
        #expect(try all(context).count == 4)
    }

    @Test("Bölünen giderin alacağı kalan kayda bağlanır; ikisi de bölünmüşse dokunulmaz")
    func debts() throws {
        let context = try context()
        let kept = try make(context, device: 10)
        let other = try make(context, device: 20, status: .posted)
        other.sharedRaw = "9000"
        let debt = DebtRecord(personID: UUID(), kind: .split, amount: 9_000, date: due, transactionID: other.id)
        context.insert(debt)
        try RecurringMerger.merge(context)
        #expect(debt.transactionID == kept.id)
        #expect(kept.sharedRaw == "9000")

        let late = try make(context, device: 30, status: .posted)
        context.insert(DebtRecord(personID: UUID(), kind: .split, amount: 9_000, date: due, transactionID: late.id))
        try RecurringMerger.merge(context)
        #expect(try all(context).count == 2)
    }

    @Test("İki taraf da bölünmüşse taslak onaya çevrilmez: tutar iki kez sayılmaz")
    func bothSplit() throws {
        let context = try context()
        let kept = try make(context, device: 10)
        let other = try make(context, device: 20, status: .posted)
        for transaction in [kept, other] {
            context.insert(DebtRecord(personID: UUID(), kind: .split, amount: 9_000, date: due, transactionID: transaction.id))
        }
        try RecurringMerger.merge(context)
        #expect(kept.status == .draft)
        #expect(kept.account?.balance.amount == -18_000)
    }

    @Test("Atlanan ya da silinen vade başka cihazın taslağıyla geri gelmez; onaylı kayıt silinmez", arguments: [true, false])
    func skipped(viaStore: Bool) throws {
        let context = try context()
        let draft = try make(context, device: 10)
        if viaStore { try RecurringStore(context: context).skip(draft) } else { try LedgerStore(context: context).delete(draft) }
        try make(context, device: 20)
        try RecurringMerger.merge(context)
        #expect(try all(context).isEmpty)
        try make(context, device: 30, status: .posted)
        try RecurringMerger.merge(context)
        #expect(try all(context).count == 1)
    }

    @Test("Atlanan vade, kuralın son vadesi geri alınsa da yeniden üretilmez")
    func generatorRespectsSkip() throws {
        let context = try context()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let store = RecurringStore(context: context)
        let rule = RecurringRule(kind: .expense, amount: 100, frequency: .monthly(day: 1),
                                 start: calendar.date(from: DateComponents(year: 2026, month: 10, day: 1))!)
        context.insert(rule)
        rule.account = try LedgerStore(context: context).activeAccounts().first
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 5))!
        let drafts = try store.generateDrafts(now: now, calendar: calendar)
        #expect(drafts.count == 2)
        try store.skip(drafts[0])
        rule.lastDue = nil  // Eşitlemede diğer cihazın eski değeri kazandı.
        #expect(try store.generateDrafts(now: now, calendar: calendar).isEmpty)
        #expect(try store.pendingDrafts().count == 1)
    }
}
