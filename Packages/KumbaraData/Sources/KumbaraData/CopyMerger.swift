import Foundation
import KumbaraCore
import SwiftData

/// Aynı kaydın iki kopyasını teke indirir (specs/09 §3.3): yakındaki cihazla eşitlenen kayıt, sonradan iCloud'dan
/// bir de öteki cihazın kopyası olarak iner; CloudKit bizim kimliğimizi bilmez.
///
/// Kalacak kopya, her kopyada farklı olan ve bir daha değişmeyen damgayla seçilir (`createdAt`in saniye altı kısmı;
/// kategoride `seededAt`). Damgalar eşitse hiçbirine dokunulmaz: iki cihaz farklı kopyayı silerse kayıt kaybolurdu.
@MainActor
enum CopyMerger {
    /// Kaydetmez.
    static func merge(_ context: ModelContext) throws {
        // Hesap ve kategori silinmez, gizlenir: henüz inmemiş bir işlem ona bağlı olabilir (bkz. SeedMerger).
        try each(LedgerAccount.self, context, id: \.id, stamp: \.createdAt) { copy, kept in
            copy.id = UUID()
            copy.mergedIntoID = kept.id
            copy.isArchived = true
            copy.openingBalanceRaw = "0"
        }
        try each(LedgerCategory.self, context, id: \.id, stamp: { $0.seededAt ?? .distantPast }) { copy, kept in
            copy.id = UUID()
            copy.mergedIntoID = kept.id
            copy.isArchived = true
        }
        try relink(context)

        try each(LedgerTransaction.self, context, id: \.id, stamp: \.createdAt) { copy, kept in
            if copy.updatedAt.timeIntervalSince(kept.updatedAt) > 1 { RecurringMerger.copy(copy, to: kept) }
            context.delete(copy)
        }
        func remove<T: PersistentModel>(_: T.Type, _ id: (T) -> UUID, _ stamp: (T) -> Date) throws {
            try each(T.self, context, id: id, stamp: stamp) { copy, _ in context.delete(copy) }
        }
        try remove(AssetTrade.self, \.id, \.createdAt)
        try remove(CustomAsset.self, \.id, \.createdAt)
        try remove(Budget.self, \.id, \.createdAt)
        try remove(RecurringRule.self, \.id, \.createdAt)
        try remove(PriceAlert.self, \.id, \.createdAt)
        try remove(Goal.self, \.id, \.createdAt)
        try remove(SavingsPlan.self, \.id, \.createdAt)
        try remove(Person.self, \.id, \.createdAt)
        try remove(DebtRecord.self, \.id, \.createdAt)
        try remove(RentContract.self, \.id, \.createdAt)
        try remove(Loan.self, \.id, \.createdAt)
    }

    private static func each<T: PersistentModel>(_: T.Type, _ context: ModelContext, id: (T) -> UUID, stamp: (T) -> Date,
                                                 _ absorb: (_ copy: T, _ kept: T) -> Void) throws {
        let groups = Dictionary(grouping: try context.fetch(FetchDescriptor<T>()), by: id)
        for group in groups.values where group.count > 1 {
            let sorted = group.sorted { stamp($0) < stamp($1) }
            guard stamp(sorted[0]) < stamp(sorted[1]) else { continue }
            for copy in sorted.dropFirst() { absorb(copy, sorted[0]) }
        }
    }

    /// Gizli kopyaya bağlı kayıtlar, sonradan inenler dahil, asıla taşınır.
    private static func relink(_ context: ModelContext) throws {
        let accounts = try context.fetch(FetchDescriptor<LedgerAccount>())
        let visibleAccounts = Dictionary(accounts.filter { $0.mergedIntoID == nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for copy in accounts {
            guard let kept = copy.mergedIntoID.flatMap({ visibleAccounts[$0] }) else { continue }
            for item in copy.transactions ?? [] { item.account = kept }
            for item in copy.incomingTransfers ?? [] { item.toAccount = kept }
            for item in copy.recurringRules ?? [] { item.account = kept }
        }
        let categories = try context.fetch(FetchDescriptor<LedgerCategory>())
        let visible = Dictionary(categories.filter { $0.mergedIntoID == nil }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for copy in categories {
            guard let kept = copy.mergedIntoID.flatMap({ visible[$0] }) else { continue }
            for item in copy.transactions ?? [] { item.category = kept }
            for item in copy.merchantMemories ?? [] { item.category = kept }
            for item in copy.budgets ?? [] { item.category = kept }
            for item in copy.recurringRules ?? [] { item.category = kept }
            for child in copy.children ?? [] where child.mergedIntoID == nil { child.parent = kept }
        }
    }

    // MARK: Damga

    /// Yakından gelen kaydın oluşturma anı: saniyesi aynı kalır (yedek biçimi saniyeyi taşır), saniye altı kopyaya özeldir.
    /// Var olan kaydın damgası değişmez.
    static func stamped(_ current: Date, _ record: Date) -> Date {
        let second = record.timeIntervalSinceReferenceDate.rounded(.down)
        if current.timeIntervalSinceReferenceDate.rounded(.down) == second { return current }
        return Date(timeIntervalSinceReferenceDate: second + .random(in: 0.01..<0.99))
    }

    /// Kategoride oluşturma anı yoktur; tohum olmayanın `seededAt`i yalnız damgadır ve eşitlemede gönderilmez.
    static func stampedCategory(_ current: Date?, isNew: Bool, _ record: Date?) -> Date? {
        if let record { return stamped(current ?? .distantPast, record) }
        return isNew ? Date.distantPast.addingTimeInterval(.random(in: 1..<1_000)) : current
    }

    static func seededAt(_ category: LedgerCategory) -> Date? {
        category.seededAt.flatMap { $0 < Date(timeIntervalSince1970: 0) ? nil : $0 }
    }
}
