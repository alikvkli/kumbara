import Foundation
import KumbaraCore
import SwiftData

/// Eşitlenmeden açılan iki cihazın aynı vade için ürettiği kayıtları teke indirir (specs/09 §1.2).
///
/// Kalacak kayıt yalnız **değişmeyen** alanlarla (`createdAt`, `id`) seçilir: duruma bakılsaydı iki cihaz
/// farklı kayıtları silebilir ve ödeme tamamen kaybolurdu. Onay bilgisi kalan kayda taşınır.
@MainActor
public enum RecurringMerger {
    public static func merge(_ context: ModelContext) throws {
        let recurring = try context.fetch(FetchDescriptor<LedgerTransaction>(predicate: #Predicate { $0.recurrenceID != nil }))
        guard !recurring.isEmpty else { return }
        let skipped = try skippedKeys(context)
        var groups: [String: [LedgerTransaction]] = [:]
        for transaction in recurring {
            guard let key = skipKey(transaction) else { continue }
            if transaction.status == .draft, skipped.contains(key) {
                context.delete(transaction)  // Diğer cihazda atlanan vade.
            } else {
                groups[key, default: []].append(transaction)
            }
        }
        for group in groups.values where group.count > 1 {
            let sorted = group.sorted {
                $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id.uuidString < $1.id.uuidString
            }
            for other in sorted.dropFirst() where other.id != sorted[0].id {
                try absorb(other, into: sorted[0], context)
            }
        }
        if context.hasChanges { try context.save() }
    }

    private static func absorb(_ other: LedgerTransaction, into kept: LedgerTransaction, _ context: ModelContext) throws {
        let (id, keptID): (UUID?, UUID?) = (other.id, kept.id)
        let debts = try context.fetch(FetchDescriptor<DebtRecord>(predicate: #Predicate { $0.transactionID == id }))
        // Bölme iki kayıtta da varsa alacak iki kez yazılmasın: hiçbir şeye dokunmadan bırak.
        guard try debts.isEmpty
            || context.fetchCount(FetchDescriptor<DebtRecord>(predicate: #Predicate { $0.transactionID == keptID })) == 0
        else { return }
        switch (kept.status, other.status) {
        case (.draft, .posted):
            copy(other, to: kept)
        case (.draft, .draft):
            if isEdited(other), !isEdited(kept) { copy(other, to: kept) }
        case (.posted, .posted):
            // İkisi de onaylanmış ve farklıysa hangisinin doğru olduğunu bilemeyiz: ikisi de kalır.
            guard isSame(kept, other) else { return }
        default:
            break  // Kalan onaylı, öteki bekleyen taslak.
        }
        if !debts.isEmpty {
            for debt in debts { debt.transactionID = kept.id }
            kept.sharedRaw = other.sharedRaw
        }
        context.delete(other)
    }

    private static func copy(_ source: LedgerTransaction, to target: LedgerTransaction) {
        target.amountRaw = source.amountRaw
        target.currencyRaw = source.currencyRaw
        target.kindRaw = source.kindRaw
        target.statusRaw = source.statusRaw
        target.date = source.date
        target.account = source.account
        target.toAccount = source.toAccount
        target.category = source.category
        target.merchant = source.merchant
        target.merchantKey = source.merchantKey
        target.note = source.note
        target.sharedRaw = source.sharedRaw
        target.updatedAt = source.updatedAt
    }

    private static func isEdited(_ transaction: LedgerTransaction) -> Bool {
        transaction.updatedAt.timeIntervalSince(transaction.createdAt) > 1
    }

    private static func isSame(_ a: LedgerTransaction, _ b: LedgerTransaction) -> Bool {
        a.amountRaw == b.amountRaw && a.currencyRaw == b.currencyRaw && a.kindRaw == b.kindRaw
            && a.account?.id == b.account?.id && a.toAccount?.id == b.toAccount?.id && a.category?.id == b.category?.id
            && a.merchantKey == b.merchantKey && a.note == b.note
            && abs(a.date.timeIntervalSince(b.date)) < 86_400
    }

    // MARK: Atlanan vadeler

    private static let prefix = "skip:"

    /// "skip:<kural>:<gün>". Gün, vadenin öğlesinin UTC günüdür: iki cihazın saat dilimi farklı olsa da aynı çıkar.
    static func skipKey(rule: UUID, due: Date) -> String {
        "\(prefix)\(rule.uuidString):\(Int((due.timeIntervalSince1970 + 43_200) / 86_400))"
    }

    static func skipKey(_ transaction: LedgerTransaction) -> String? {
        guard let rule = transaction.recurrenceID, let due = transaction.dueDay else { return nil }
        return skipKey(rule: rule, due: due)
    }

    static func skippedKeys(_ context: ModelContext) throws -> Set<String> {
        Set(try context.fetch(FetchDescriptor<NotificationLog>()).map(\.key).filter { $0.hasPrefix(prefix) })
    }

    /// Silinen vadenin başka cihazdaki taslağı geri getirmesini önler. Kaydetmez.
    static func markSkipped(_ transaction: LedgerTransaction, _ context: ModelContext) throws {
        guard let key = skipKey(transaction), try !skippedKeys(context).contains(key) else { return }
        context.insert(NotificationLog(key: key))
    }
}
