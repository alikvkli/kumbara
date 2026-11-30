import Foundation
import KumbaraCore
import SwiftData
import Testing
@testable import KumbaraData

@MainActor
@Suite("LedgerStore")
struct LedgerStoreTests {
    let container: ModelContainer
    let store: LedgerStore
    let tr = Locale(identifier: "tr_TR")

    init() throws {
        container = try KumbaraContainer.make(inMemory: true)
        store = LedgerStore(context: container.mainContext)
        try LedgerSeeder.seedIfNeeded(container.mainContext, locale: tr)
    }

    private func category(_ key: String) throws -> LedgerCategory {
        try #require(try container.mainContext.fetch(FetchDescriptor<LedgerCategory>()).first { $0.seedKey == key })
    }

    @Test("Seed: tüm varsayılan kategoriler + Nakit hesabı; tekrar çağrı çoğaltmaz")
    func seeding() throws {
        let context = container.mainContext
        #expect(try context.fetchCount(FetchDescriptor<LedgerCategory>()) == DefaultCategories.allKeys.count)
        try LedgerSeeder.seedIfNeeded(context, locale: tr)
        #expect(try context.fetchCount(FetchDescriptor<LedgerCategory>()) == DefaultCategories.allKeys.count)
        let accounts = try store.activeAccounts()
        #expect(accounts.map(\.name) == ["Nakit"])
        #expect(accounts.first?.currency == .TRY)
        #expect(try category("market.food").parent?.seedKey == "market")
        #expect(try category("market.food").resolvedSymbol == "carrot")
        // İkonu boş alt kategori (kullanıcının eklediği gibi) üst kategorinin ikonunu kullanır.
        try category("market.food").symbol = ""
        #expect(try category("market.food").resolvedSymbol == "cart")
        #expect(try category("market.food").path == "Market › Gıda")
    }

    @Test("Kaydet → oku: tutar Decimal hassasiyetinde, satıcı normalize")
    func saveAndRead() throws {
        let cash = try #require(try store.defaultAccount())
        let market = try category("market")
        let draft = TransactionDraft(kind: .expense, amount: Decimal(canonical: "1249.90"), date: .now,
                                     account: cash.ref, category: market.ref, merchant: "  MİGROS TİC. A.Ş. ")
        let saved = try store.save(draft)
        #expect(saved.amount == Money(Decimal(canonical: "1249.9")!, .TRY))
        #expect(saved.merchant == "MİGROS TİC. A.Ş.")
        #expect(saved.merchantKey == "migros")
        #expect(saved.signedAmount == Money(Decimal(canonical: "-1249.9")!, .TRY))
        #expect(cash.balance == Money(Decimal(canonical: "-1249.9")!, .TRY))
    }

    @Test("Geçersiz taslak reddedilir")
    func invalid() throws {
        #expect(throws: LedgerStoreError.invalid([.missingAmount, .missingAccount])) {
            try store.save(TransactionDraft())
        }
        let ghost = TransactionDraft.AccountRef(id: UUID(), currency: .TRY)
        #expect(throws: LedgerStoreError.accountNotFound) {
            try store.save(TransactionDraft(amount: 5, account: ghost))
        }
    }

    @Test("Satıcı hafızası: ikinci girişte kategori önerilir (REQ-L6)")
    func merchantLearning() throws {
        let cash = try #require(try store.defaultAccount())
        let market = try category("market"), food = try category("market.food")
        #expect(try store.suggestedCategory(forMerchant: "Migros") == nil)

        try store.save(TransactionDraft(amount: 10, date: Date(timeIntervalSince1970: 1_000), account: cash.ref,
                                        category: market.ref, merchant: "MİGROS"))
        #expect(try store.suggestedCategory(forMerchant: "migros")?.id == market.id)

        try store.save(TransactionDraft(amount: 10, date: Date(timeIntervalSince1970: 2_000), account: cash.ref,
                                        category: food.ref, merchant: "Migros"))
        #expect(try store.suggestedCategory(forMerchant: "Migros")?.id == food.id)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<MerchantMemory>()) == 1)
        #expect(try store.merchantCompletions(for: "mi").map(\.displayName) == ["Migros"])
    }

    @Test("Düzenleme aynı kaydı günceller")
    func edit() throws {
        let cash = try #require(try store.defaultAccount())
        let saved = try store.save(TransactionDraft(amount: 10, account: cash.ref, merchant: "Opet"))
        var draft = saved.draft
        draft.amount = 25
        draft.kind = .income
        try store.save(draft, editing: saved)
        let all = try container.mainContext.fetch(FetchDescriptor<LedgerTransaction>())
        #expect(all.count == 1)
        #expect(all.first?.amount == Money(25, .TRY))
        #expect(all.first?.kind == .income)
    }

    @Test("Transfer: iki hesap, toplamlara girmez, bakiyeler doğru")
    func transfer() throws {
        let cash = try #require(try store.defaultAccount())
        let bank = LedgerAccount(name: "Banka", kind: .bank, currency: .TRY, openingBalance: 10_000, sortIndex: 1)
        container.mainContext.insert(bank)
        try container.mainContext.save()

        try store.save(TransactionDraft(kind: .transfer, amount: 2_000, account: bank.ref, toAccount: cash.ref,
                                        merchant: "yok sayılır"))
        #expect(bank.balance == Money(8_000, .TRY))
        #expect(cash.balance == Money(2_000, .TRY))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let summary = try store.summary(for: LedgerMonth(containing: .now, calendar: calendar),
                                        currency: .TRY, calendar: calendar)
        #expect(summary.expense == .zero(.TRY))
        #expect(summary.income == .zero(.TRY))
        let transfer = try #require(try container.mainContext.fetch(FetchDescriptor<LedgerTransaction>()).first)
        #expect(transfer.merchant == nil)
    }

    @Test("Ön seçili hesap son kullanılan hesaptır")
    func defaultAccount() throws {
        let bank = LedgerAccount(name: "Banka", kind: .bank, currency: .TRY, sortIndex: 1)
        container.mainContext.insert(bank)
        try container.mainContext.save()
        #expect(try store.defaultAccount()?.name == "Nakit")
        try store.save(TransactionDraft(amount: 5, account: bank.ref))
        #expect(try store.defaultAccount()?.name == "Banka")
    }

    @Test("Seed anahtarıyla kategori ve tarih çevresindeki kayıtlar")
    func captureHelpers() throws {
        #expect(try store.category(seedKey: "transport.fuel")?.name == "Yakıt")
        #expect(try store.category(seedKey: "yok") == nil)
        let cash = try #require(try store.defaultAccount())
        let day = Date(timeIntervalSince1970: 1_795_700_000)
        try store.save(TransactionDraft(amount: 10, date: day, account: cash.ref, merchant: "Migros"))
        try store.save(TransactionDraft(amount: 20, date: day.addingTimeInterval(5 * 86_400), account: cash.ref))
        #expect(try store.entries(around: day.addingTimeInterval(86_400)).map(\.amount.amount) == [10])
    }

    @Test func recentCategories() throws {
        let cash = try #require(try store.defaultAccount())
        let market = try category("market"), fuel = try category("transport.fuel"), salary = try category("salary")
        try store.save(TransactionDraft(amount: 1, date: Date(timeIntervalSince1970: 1), account: cash.ref, category: market.ref))
        try store.save(TransactionDraft(amount: 1, date: Date(timeIntervalSince1970: 2), account: cash.ref, category: fuel.ref))
        try store.save(TransactionDraft(amount: 1, date: Date(timeIntervalSince1970: 3), account: cash.ref, category: market.ref))
        try store.save(TransactionDraft(kind: .income, amount: 1, date: Date(timeIntervalSince1970: 4), account: cash.ref, category: salary.ref))
        #expect(try store.recentCategories(kind: .expense).map(\.seedKey) == ["market", "transport.fuel"])
        #expect(try store.recentCategories(kind: .income).map(\.seedKey) == ["salary"])
    }
}

@MainActor
@Suite("Örnek veri")
struct DemoDataTests {
    @Test("Örnek veri geçerli kayıtlar üretir ve gelecek tarih eklemez")
    func loads() throws {
        let container = try KumbaraContainer.make(inMemory: true)
        let context = container.mainContext
        try LedgerSeeder.seedIfNeeded(context, locale: Locale(identifier: "tr_TR"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 12))!
        try DemoData.load(into: context, now: now, calendar: calendar)

        let all = try context.fetch(FetchDescriptor<LedgerTransaction>())
        // Örnek kayıtlar + spor salonu taslağı + 6 taksit (2 kesin, 4 planlı) + iki kart ödemesi (önceki ekstreler, son ekstrenin asgarisi) + Can'a verilen borç.
        #expect(all.count == 45)
        #expect(all.filter { $0.status == .draft }.map(\.merchant) == ["Semt Spor"])
        #expect(all.filter { $0.status == .planned }.count == 4)
        #expect(all.filter { $0.status != .planned }.allSatisfy { $0.date <= now })
        let summary = try LedgerStore(context: context).summary(
            for: LedgerMonth(year: 2026, month: 11), currency: .TRY, calendar: calendar)
        #expect(summary.income == Money(69_500, .TRY))
        // + bu ayın taksiti ₺2.000; Sahil Köftecisi ₺740'ın yarısı Ayşe'nin payı (bütçeye ₺370).
        #expect(summary.expense == Money(Decimal(canonical: "37435.69")!, .TRY))
        #expect(try LedgerStore(context: context).suggestedCategory(forMerchant: "çınar market")?.seedKey == "market.food")

        // Son ekstrenin yalnız asgarisi ödenmiş: kalan borç duruyor (specs/11).
        let card = try #require(try context.fetch(FetchDescriptor<LedgerAccount>()).first { $0.kind == .card })
        let statement = try #require(try InstallmentStore(context: context).statement(for: card, now: now, calendar: calendar))
        #expect(statement.lastStatement.amount > 0)
        #expect(statement.paidSinceClosing.amount == CardInterest.minimum(balance: statement.lastStatement.amount, rule: .standard))
        #expect(statement.remainingDue.amount == statement.lastStatement.amount - statement.paidSinceClosing.amount)
        // Önceki ekstreler ödenmiş: borç yalnız son ekstrenin kalanı + bu dönem; kalan limitten planlı taksitler de düşer.
        #expect(-card.balance.amount == statement.remainingDue.amount + statement.currentSpending.amount)
        #expect(card.availableLimit == 60_000 + card.balance.amount - statement.upcomingInstallments.amount)

        let portfolio = PortfolioStore(context: context, calendar: calendar)
        #expect(try portfolio.allTrades().count == 7)
        #expect(try portfolio.heldAssets().count == 4)
        #expect(try portfolio.positions().first { $0.asset == .gold(.gram24) }?.quantity == Decimal(string: "17.5"))
        #expect(try context.fetchCount(FetchDescriptor<PriceSnapshot>()) == 210 * 3)
    }
}
