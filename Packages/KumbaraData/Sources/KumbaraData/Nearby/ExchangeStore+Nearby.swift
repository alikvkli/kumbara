import Foundation
import KumbaraCore
import SwiftData

/// Yakındaki cihazla eşitlemenin depo tarafı (specs/09 §3.3): anlık hâl ve sonucu uygulama.
extension ExchangeStore {
    /// `Backup`'a alan eklenince ya da anlamı değişince artar: farklı biçimli iki sürüm eşitlenmez, yoksa eski
    /// sürüm tanımadığı alanı düşürür ve bu "düzeltme" sanılırdı.
    static let nearbyFormat = 1

    private static let keyFields = ["merchantMemories": ["key"], "snapshots": ["assetID", "day"]]

    func nearbyRecords() throws -> NearbyRecords {
        try SeedMerger.merge(context)
        var backup = try makeBackup(now: .distantPast)
        backup.rents = try rentRecords()
        // Hangi kopyanın kalacağı iki cihazda aynı bulunsun diye.
        let seeded = Dictionary(try context.fetch(FetchDescriptor<LedgerCategory>()).map { ($0.id, CopyMerger.seededAt($0)) }, uniquingKeysWith: { a, _ in a })
        for index in backup.categories.indices { backup.categories[index].seededAt = seeded[backup.categories[index].id] ?? nil }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let object = try JSONDecoder().decode(NearbyRecord.self, from: encoder.encode(backup))
        var records: NearbyRecords = [:]
        for (name, value) in object {
            guard case .array(let items) = value else { continue }
            for case .object(let record) in items {
                let id = (Self.keyFields[name] ?? ["id"]).map { record[$0]?.string ?? "" }.joined(separator: "|")
                records["\(name):\(id)"] = record
            }
        }
        // Atlanan vadeler: öteki cihazın taslağı geri gelmesin.
        for key in try RecurringMerger.skippedKeys(context) { records["skipped:\(key)"] = ["key": .string(key)] }
        return records
    }

    /// Birleştirme sonucunu depoya uygular: yalnız farklı kayıtlar yazılır. Hata olursa hiçbiri kaydedilmez.
    func applyNearby(_ result: NearbyMerge.Result, over old: NearbyRecords) throws {
        do {
            try write(result, over: old)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        try SeedMerger.merge(context)
        try RecurringMerger.merge(context)
    }

    private func write(_ result: NearbyMerge.Result, over old: NearbyRecords) throws {
        let changed = result.records.filter { old[$0.key] != $0.value }
        var object: NearbyRecord = ["version": .int(Backup.currentVersion), "exportedAt": .string("2000-01-01T00:00:00Z")]
        for name in ["accounts", "categories", "transactions", "merchantMemories", "trades", "customAssets", "snapshots", "budgets",
                     "recurringRules", "priceAlerts", "goals", "plans", "people", "debts", "rents", "loans"] {
            object[name] = .array(changed.filter { NearbyMerge.collection($0.key) == name }.map { .object($0.value) })
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup = try decoder.decode(Backup.self, from: JSONEncoder().encode(object))
        try insert(backup, updating: true)

        for key in changed.keys where NearbyMerge.collection(key) == "skipped" {
            context.insert(NotificationLog(key: String(key.dropFirst("skipped:".count))))
        }

        func ids(_ name: String, _ keys: some Sequence<String>) -> Set<UUID> {
            Set(keys.filter { NearbyMerge.collection($0) == name }.compactMap { UUID(uuidString: String($0.dropFirst(name.count + 1))) })
        }
        // Çift tohum kaydı silinmez, gizlenir (bkz. SeedMerger).
        func winners(_ name: String) -> [UUID: UUID] {
            Dictionary(uniqueKeysWithValues: result.aliases.compactMap { loser, winner in
                guard let from = ids(name, [loser]).first, let to = ids(name, [winner]).first else { return nil }
                return (from, to)
            })
        }
        let (categories, accounts) = (winners("categories"), winners("accounts"))
        for item in try context.fetch(FetchDescriptor<LedgerCategory>()) {
            if let winner = categories[item.id] { item.mergedIntoID = winner; item.isArchived = true }
        }
        for item in try context.fetch(FetchDescriptor<LedgerAccount>()) {
            if let winner = accounts[item.id] { item.mergedIntoID = winner; item.isArchived = true }
        }

        let gone = old.keys.filter { result.records[$0] == nil && result.aliases[$0] == nil }
        guard !gone.isEmpty else { return }
        func remove<T: PersistentModel>(_: T.Type, _ name: String, _ id: (T) -> UUID) throws {
            let targets = ids(name, gone)
            guard !targets.isEmpty else { return }
            for item in try context.fetch(FetchDescriptor<T>()) where targets.contains(id(item)) { context.delete(item) }
        }
        try remove(LedgerTransaction.self, "transactions") { $0.id }
        try remove(AssetTrade.self, "trades") { $0.id }
        try remove(CustomAsset.self, "customAssets") { $0.id }
        try remove(Budget.self, "budgets") { $0.id }
        try remove(RecurringRule.self, "recurringRules") { $0.id }
        try remove(PriceAlert.self, "priceAlerts") { $0.id }
        try remove(Goal.self, "goals") { $0.id }
        try remove(SavingsPlan.self, "plans") { $0.id }
        try remove(DebtRecord.self, "debts") { $0.id }
        try remove(Person.self, "people") { $0.id }
        try remove(RentContract.self, "rents") { $0.id }
        try remove(Loan.self, "loans") { $0.id }
        try remove(LedgerAccount.self, "accounts") { $0.id }
        try remove(LedgerCategory.self, "categories") { $0.id }
        let days = Set(gone.filter { NearbyMerge.collection($0) == "snapshots" }.map { String($0.dropFirst("snapshots:".count)) })
        if !days.isEmpty {
            for item in try context.fetch(FetchDescriptor<PriceSnapshot>())
            where days.contains("\(item.assetID)|\(item.day.formatted(.iso8601))") { context.delete(item) }
        }
        let memories = Set(gone.filter { NearbyMerge.collection($0) == "merchantMemories" }.map { String($0.dropFirst("merchantMemories:".count)) })
        if !memories.isEmpty {
            for item in try context.fetch(FetchDescriptor<MerchantMemory>()) where memories.contains(item.key) { context.delete(item) }
        }
    }
}
