import Foundation
import KumbaraCore
import SwiftData
import Testing
@testable import KumbaraData

@Suite("Tohum kayıtların birleşmesi (specs/09 §1.1)")
@MainActor
struct SeedMergerTests {
    private let containers = ContainerBag()
    private let early = Date(timeIntervalSince1970: 1_000)
    private let late = Date(timeIntervalSince1970: 2_000)

    /// Bir cihazın tohumladığı depo + ikinci cihazın eşitlemeyle inen tohumları.
    private func twoDevices() throws -> ModelContext {
        let context = try containers.make()
        try LedgerSeeder.seedIfNeeded(context, locale: Locale(identifier: "tr_TR"), now: early)
        for (index, seed) in DefaultCategories.all.enumerated() {
            let parent = LedgerCategory(name: "B \(seed.key)", kind: seed.kind, symbol: "", color: seed.color,
                                        seedKey: seed.key, sortIndex: index)
            parent.seededAt = late
            context.insert(parent)
            for child in seed.children {
                let category = LedgerCategory(name: "B \(child.key)", kind: child.kind, symbol: "", color: child.color,
                                              parent: parent, seedKey: child.key)
                category.seededAt = late
                context.insert(category)
            }
        }
        let cash = LedgerAccount(name: "Nakit", kind: .cash, currency: .TRY)
        cash.seedKey = LedgerSeeder.cashAccountKey
        cash.createdAt = late
        context.insert(cash)
        try context.save()
        return context
    }

    private func category(_ key: String, _ date: Date, _ context: ModelContext) throws -> LedgerCategory {
        try #require(try context.fetch(FetchDescriptor<LedgerCategory>()).first { $0.seedKey == key && $0.seededAt == date })
    }

    private func cash(_ date: Date, _ context: ModelContext) throws -> LedgerAccount {
        try #require(try context.fetch(FetchDescriptor<LedgerAccount>()).first { $0.createdAt == date })
    }

    @discardableResult
    private func spend(_ amount: Decimal, _ category: LedgerCategory, _ account: LedgerAccount,
                       _ context: ModelContext) throws -> LedgerTransaction {
        let transaction = LedgerTransaction(date: late, amount: Money(amount, .TRY), kind: .expense)
        context.insert(transaction)
        transaction.category = category
        transaction.account = account
        try context.save()
        return transaction
    }

    @Test("Her varsayılan kategori ve Nakit bir kez görünür; hiçbir kayıt silinmez; tekrar çağrı değiştirmez (AC-X2-1)")
    func hidesDuplicates() throws {
        let context = try twoDevices()
        try SeedMerger.merge(context)
        for _ in 0..<2 {
            let all = try context.fetch(FetchDescriptor<LedgerCategory>())
            let visible = all.filter { $0.mergedIntoID == nil }
            #expect(all.count == 2 * DefaultCategories.allKeys.count)
            #expect(visible.count == DefaultCategories.allKeys.count)
            #expect(visible.allSatisfy { $0.seededAt == early && !$0.isArchived })
            #expect(visible.allSatisfy { $0.parent?.mergedIntoID == nil })
            #expect(all.filter { $0.mergedIntoID != nil }.allSatisfy { $0.isArchived })
            #expect(try LedgerStore(context: context).activeAccounts().map(\.createdAt) == [early])
            #expect(try LedgerStore(context: context).category(seedKey: "market")?.seededAt == early)
            try SeedMerger.merge(context)
        }
        try LedgerSeeder.seedIfNeeded(context)
        #expect(try context.fetchCount(FetchDescriptor<LedgerCategory>()) == 2 * DefaultCategories.allKeys.count)
    }

    @Test("Bağlı kayıtların hepsi asıla taşınır; toplam bakiye değişmez")
    func movesReferences() throws {
        let context = try twoDevices()
        let (loser, winner) = (try category("market", late, context), try category("market", early, context))
        let (cashB, cashA) = (try cash(late, context), try cash(early, context))
        let transaction = try spend(40, loser, cashB, context)
        try spend(10, winner, cashA, context)
        let memory = MerchantMemory(key: "migros", displayName: "Migros", category: loser, lastUsed: late, useCount: 1)
        let rule = RecurringRule(kind: .expense, amount: 5, frequency: .monthly(day: 1), start: late)
        let own = LedgerCategory(name: "Pazar", kind: .expense, symbol: "", color: .gray, parent: loser)
        let budget = Budget(category: loser, history: BudgetLimitHistory())
        let loan = Loan(name: "K", terms: LoanTerms(kind: .personal, principal: 100, monthlyRate: 1, taxRate: 0,
                                                    termMonths: 12, firstDue: late, payment: nil, isVariableRate: false))
        context.insert(memory); context.insert(rule); context.insert(own); context.insert(budget); context.insert(loan)
        rule.category = loser
        rule.account = cashB
        loan.categoryID = loser.id
        loan.accountID = cashB.id
        let before = cashA.balance.amount + cashB.balance.amount

        try SeedMerger.merge(context)

        #expect(transaction.category?.id == winner.id)
        #expect(transaction.account?.id == cashA.id)
        #expect(memory.category?.id == winner.id)
        #expect(rule.category?.id == winner.id)
        #expect(rule.account?.id == cashA.id)
        #expect(own.parent?.id == winner.id)
        #expect(budget.category?.id == winner.id)
        #expect(loan.categoryID == winner.id)
        #expect(loan.accountID == cashA.id)
        #expect(before == -50)
        #expect(cashA.balance.amount == before)
        #expect(cashB.balance.amount == 0)
    }

    @Test("Birleşmeden sonra inen işlem de taşınır")
    func lateArrival() throws {
        let context = try twoDevices()
        try SeedMerger.merge(context)
        let transaction = try spend(7, try category("market.food", late, context), try cash(late, context), context)
        try SeedMerger.merge(context)
        #expect(transaction.category?.seededAt == early)
        #expect(transaction.account?.createdAt == early)
    }

    @Test("Açılış bakiyesi olan Nakit asıldır; ikisinde de varsa ikisi de görünür ve toplanmaz")
    func openingBalances() throws {
        let context = try twoDevices()
        try SeedMerger.merge(context)
        let (a, b) = (try cash(early, context), try cash(late, context))
        b.openingBalance = Money(50, .TRY)
        try SeedMerger.merge(context)
        #expect(b.mergedIntoID == nil && !b.isArchived)
        #expect(a.mergedIntoID == b.id)

        a.openingBalance = Money(100, .TRY)
        try SeedMerger.merge(context)
        #expect(try LedgerStore(context: context).activeAccounts().count == 2)
        #expect(a.openingBalance.amount == 100 && b.openingBalance.amount == 50)
    }

    @Test("Kullanıcının arşivlediği asıl arşivde kalır; asılı giden kopya yeniden görünür")
    func archiveAndOrphan() throws {
        let context = try twoDevices()
        let winner = try category("subscriptions", early, context)
        winner.isArchived = true
        try SeedMerger.merge(context)
        #expect(winner.isArchived && winner.mergedIntoID == nil)

        let market = try category("market.food", early, context)
        context.delete(market)
        try context.save()
        try SeedMerger.merge(context)
        let copy = try category("market.food", late, context)
        #expect(copy.mergedIntoID == nil && !copy.isArchived)
        #expect(copy.parent?.mergedIntoID == nil)
    }

    @Test("Aynı kategorinin iki bütçesinden en eskisi geçerli; silinince ikisi de gider")
    func budgets() throws {
        let context = try twoDevices()
        for date in [late, early] {
            let budget = Budget(category: try category("market", date, context), history: BudgetLimitHistory())
            budget.createdAt = date
            context.insert(budget)
        }
        try SeedMerger.merge(context)
        let store = BudgetStore(context: context)
        let visible = try store.budgets()
        #expect(visible.map(\.createdAt) == [early])
        try store.delete(try #require(visible.first))
        #expect(try context.fetchCount(FetchDescriptor<Budget>()) == 0)
    }

    @Test("Yedek gizli kopyaları içermez; boş depoya geri yüklenince kategoriler tekil")
    func backup() throws {
        let context = try twoDevices()
        try spend(9, try category("market.food", late, context), try cash(late, context), context)
        let data = try ExchangeStore(context: context).backupJSON()
        let target = try containers.make()
        try ExchangeStore(context: target).restore(data, mode: .replace)
        #expect(try target.fetchCount(FetchDescriptor<LedgerCategory>()) == DefaultCategories.allKeys.count)
        let account = try #require(try target.fetch(FetchDescriptor<LedgerAccount>()).first)
        #expect(account.seedKey == LedgerSeeder.cashAccountKey)
        #expect(account.balance.amount == -9)
        #expect(try target.fetch(FetchDescriptor<LedgerTransaction>()).first?.category?.seedKey == "market.food")
    }

    @Test("Anahtarsız eski Nakit hesabı işaretlenir")
    func stampsLegacyCash() throws {
        let context = try containers.make()
        let cash = LedgerAccount(name: "Nakit", kind: .cash, currency: .TRY)
        context.insert(cash)
        try LedgerSeeder.seedIfNeeded(context)
        #expect(cash.seedKey == LedgerSeeder.cashAccountKey)
    }
}
