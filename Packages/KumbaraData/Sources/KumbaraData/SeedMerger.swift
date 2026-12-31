import Foundation
import KumbaraCore
import SwiftData

/// iCloud ile gelen mükerrer tohum kayıtlarını birleştirir (specs/09 §1.1). Kayıt silmez: eşitlemede
/// silme, henüz inmemiş işlemleri sahipsiz bırakır ve bütçe gibi bağlı kayıtları zincirleme götürürdü.
@MainActor
public enum SeedMerger {
    /// Tekrar çağrılması güvenlidir; değişiklik yoksa kaydetmez.
    public static func merge(_ context: ModelContext) throws {
        try CopyMerger.merge(context)
        try mergeCategories(context)
        try mergeAccounts(context)
        if context.hasChanges { try context.save() }
    }

    private static func mergeCategories(_ context: ModelContext) throws {
        let all = try context.fetch(FetchDescriptor<LedgerCategory>())
        var pairs: [(loser: LedgerCategory, winner: LedgerCategory)] = []
        for group in groups(all, key: \.seedKey) {
            let sorted = group.sorted { precedes(($0.seededAt ?? .distantPast, $0.id), ($1.seededAt ?? .distantPast, $1.id)) }
            let winner = sorted[0]
            reveal(winner)
            for loser in sorted.dropFirst() where loser.id != winner.id {
                if loser.mergedIntoID != winner.id { loser.mergedIntoID = winner.id }
                if !loser.isArchived { loser.isArchived = true }
                pairs.append((loser, winner))
            }
        }
        guard !pairs.isEmpty else { return }

        let loans = try context.fetch(FetchDescriptor<Loan>())
        for (loser, winner) in pairs {
            for item in loser.transactions ?? [] { item.category = winner }
            for item in loser.merchantMemories ?? [] { item.category = winner }
            for item in loser.budgets ?? [] { item.category = winner }
            for item in loser.recurringRules ?? [] { item.category = winner }
            // Gizli alt kategoriler gizli üstlerinde kalır; ötekiler (kullanıcının eklediği) taşınır.
            for child in loser.children ?? [] where child.mergedIntoID == nil { child.parent = winner }
            for loan in loans where loan.categoryID == loser.id { loan.categoryID = winner.id }
        }
    }

    private static func mergeAccounts(_ context: ModelContext) throws {
        let all = try context.fetch(FetchDescriptor<LedgerAccount>())
            .filter { $0.kind == .cash && $0.currency == .TRY && (!$0.isArchived || $0.mergedIntoID != nil) }
        var pairs: [(loser: LedgerAccount, winner: LedgerAccount)] = []
        for group in groups(all, key: \.seedKey) {
            let sorted = group.sorted { a, b in
                let (aEmpty, bEmpty) = (a.openingBalance.amount == 0, b.openingBalance.amount == 0)
                return aEmpty != bEmpty ? bEmpty : precedes((a.createdAt, a.id), (b.createdAt, b.id))
            }
            let winner = sorted[0]
            for account in sorted {
                // Açılış bakiyesi olan hesap gizlenmez: para kaybolmuş görünürdü.
                guard account.id != winner.id, account.openingBalance.amount == 0 else {
                    reveal(account)
                    continue
                }
                if account.mergedIntoID != winner.id { account.mergedIntoID = winner.id }
                if !account.isArchived { account.isArchived = true }
                pairs.append((account, winner))
            }
        }
        guard !pairs.isEmpty else { return }

        let loans = try context.fetch(FetchDescriptor<Loan>())
        for (loser, winner) in pairs {
            for item in loser.transactions ?? [] { item.account = winner }
            for item in loser.incomingTransfers ?? [] { item.toAccount = winner }
            for item in loser.recurringRules ?? [] { item.account = winner }
            for loan in loans where loan.accountID == loser.id { loan.accountID = winner.id }
        }
    }

    /// Tohum anahtarına göre gruplar. Tek kalan gizli kayıt da döner ki asılı gitmişse yeniden görünsün.
    private static func groups<T>(_ items: [T], key: (T) -> String?) -> [[T]] {
        var result: [String: [T]] = [:]
        for item in items {
            if let key = key(item) { result[key, default: []].append(item) }
        }
        return Array(result.values)
    }

    private static func precedes(_ a: (Date, UUID), _ b: (Date, UUID)) -> Bool {
        a.0 != b.0 ? a.0 < b.0 : a.1.uuidString < b.1.uuidString
    }

    private static func reveal(_ category: LedgerCategory) {
        guard category.mergedIntoID != nil else { return }
        category.mergedIntoID = nil
        category.isArchived = false
    }

    private static func reveal(_ account: LedgerAccount) {
        guard account.mergedIntoID != nil else { return }
        account.mergedIntoID = nil
        account.isArchived = false
    }
}
