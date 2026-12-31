import Foundation
import KumbaraCore
import SwiftData

public enum KumbaraContainer {
    /// Uygulama, paylaş uzantısı ve widget'ların ortak kapsayıcısı (specs/09 §0).
    public static let appGroup = CaptureInbox.appGroup
    static let storeName = "Kumbara"
    /// CloudKit kapsayıcısı (REQ-X2, specs/09 §1). Etkinleştirme: README › "iCloud eşitlemeyi açma".
    public static let cloudContainer = "iCloud.com.alikvkli.kumbara"

    /// Uygulamanın kalıcı deposu. App Group kapsayıcısında durur ki widget'lar ve kontroller aynı
    /// veriyi okuyabilsin; kapsayıcı yoksa (imzasız derleme) uygulamanın kendi klasörüne düşer.
    ///
    /// `iCloudSync`: aynı yerel depo kullanıcının özel iCloud veritabanıyla eşitlenir (varsayılan kapalı).
    /// Uygulama iCloud yetkisiyle imzalanmadıysa açılmamalıdır; çağıran taraf bunu derleme bayrağıyla
    /// (`ICLOUD`) güvenceye alır.
    public static func make(inMemory: Bool = false, iCloudSync: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let configuration: ModelConfiguration
        if inMemory {
            // Bellek içi depolar (test, UI testi) birbirine karışmasın diye her biri ayrı adla açılır.
            configuration = ModelConfiguration("Kumbara-\(UUID().uuidString)", schema: schema,
                                               isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else {
            let url = try storeURL()
            configuration = ModelConfiguration(storeName, schema: schema, url: url,
                                               cloudKitDatabase: iCloudSync ? .private(cloudContainer) : .none)
        }
        return try ModelContainer(for: schema, migrationPlan: KumbaraMigrationPlan.self,
                                  configurations: configuration)
    }

    /// Deponun yeri. App Group varsa oradadır; eski (uygulama klasöründeki) depo varsa bir kez taşınır.
    static func storeURL(fileManager: FileManager = .default) throws -> URL {
        let legacyDirectory = URL.applicationSupportDirectory
        guard let group = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            try fileManager.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)
            return legacyDirectory.appending(path: "\(storeName).store")
        }
        let directory = group.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try moveLegacyStore(from: legacyDirectory, to: directory, fileManager: fileManager)
        return directory.appending(path: "\(storeName).store")
    }

    /// Deponun dosyaları (ana dosya ve SQLite yan dosyaları); kurtarma ekranı paylaşmak için kullanır.
    public static func storeFiles(fileManager: FileManager = .default) -> [URL] {
        guard let main = try? storeURL(fileManager: fileManager) else { return [] }
        return ["", "-wal", "-shm"].map { URL(fileURLWithPath: main.path + $0) }
            .filter { fileManager.fileExists(atPath: $0.path) }
    }

    /// Açılamayan depoyu silmeden kenara alır: dosyalar `Kumbara-acilamayan-<zaman>.store*` adıyla
    /// aynı klasörde kalır; bir sonraki açılışta yeni, boş bir depo oluşur. Taşınan ana dosyayı döndürür.
    @discardableResult
    public static func setAsideStore(now: Date = .now, fileManager: FileManager = .default) throws -> URL? {
        let main = try storeURL(fileManager: fileManager)
        return try setAside(main, now: now, fileManager: fileManager)
    }

    static func setAside(_ main: URL, now: Date, fileManager: FileManager) throws -> URL? {
        guard fileManager.fileExists(atPath: main.path) else { return nil }
        let stamp = Int(now.timeIntervalSince1970)
        let directory = main.deletingLastPathComponent()
        let target = directory.appending(path: "\(storeName)-acilamayan-\(stamp).store")
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: main.path + suffix)
            guard fileManager.fileExists(atPath: from.path) else { continue }
            try fileManager.moveItem(at: from, to: URL(fileURLWithPath: target.path + suffix))
        }
        return target
    }

    /// Eski depoyu (ana dosya + `-wal`, `-shm`) yeni klasöre taşır. Hedefte depo varsa dokunmaz
    /// (veri asla üzerine yazılmaz); kaynakta yoksa bir şey yapmaz.
    static func moveLegacyStore(from source: URL, to destination: URL, fileManager: FileManager = .default) throws {
        let main = "\(storeName).store"
        guard fileManager.fileExists(atPath: source.appending(path: main).path),
              !fileManager.fileExists(atPath: destination.appending(path: main).path) else { return }
        for suffix in ["", "-wal", "-shm"] {
            let from = source.appending(path: main + suffix)
            guard fileManager.fileExists(atPath: from.path) else { continue }
            try fileManager.moveItem(at: from, to: destination.appending(path: main + suffix))
        }
    }
}

/// İlk açılış verisi (REQ-L5): varsayılan kategoriler ve bir "Nakit" hesabı.
/// Tekrar çağrılması güvenlidir; mevcut seed anahtarları yeniden oluşturulmaz.
@MainActor
public enum LedgerSeeder {
    static let cashAccountKey = "cash"

    /// Depoda kullanıcının girdiği bir kayıt var mı; yalnız tohum verisi (kategoriler ve boş "Nakit") varsa yok.
    /// iCloud'dan ilk indirmenin bir şey getirip getirmediği buna bakılarak anlaşılır (specs/09 §1.3).
    public static func hasUserRecords(_ context: ModelContext) throws -> Bool {
        func has<T: PersistentModel>(_: T.Type) throws -> Bool { try context.fetchCount(FetchDescriptor<T>()) > 0 }
        if try has(LedgerTransaction.self) || has(AssetTrade.self) || has(RecurringRule.self) { return true }
        if try has(Budget.self) || has(Goal.self) || has(SavingsPlan.self) || has(PriceAlert.self) { return true }
        if try has(DebtRecord.self) || has(RentContract.self) || has(Loan.self) { return true }
        return try context.fetch(FetchDescriptor<LedgerAccount>())
            .contains { $0.seedKey == nil || $0.openingBalance.amount != 0 }
    }

    public static func seedIfNeeded(_ context: ModelContext, locale: Locale = .current, now: Date = .now) throws {
        let existingKeys = Set(try context.fetch(FetchDescriptor<LedgerCategory>()).compactMap(\.seedKey))

        for (index, seed) in DefaultCategories.all.enumerated() where !existingKeys.contains(seed.key) {
            let parent = LedgerCategory(name: seed.name(for: locale), kind: seed.kind, symbol: seed.symbol ?? "",
                                        color: seed.color, seedKey: seed.key, sortIndex: index)
            parent.seededAt = now
            context.insert(parent)
            for (childIndex, child) in seed.children.enumerated() where !existingKeys.contains(child.key) {
                let category = LedgerCategory(name: child.name(for: locale), kind: child.kind,
                                              symbol: child.symbol ?? "", color: child.color,
                                              parent: parent, seedKey: child.key, sortIndex: childIndex)
                category.seededAt = now
                context.insert(category)
            }
        }

        // Varsayılan ikonu sonradan değişen kategoriler; kullanıcının seçtiği ikona dokunulmaz.
        for category in try context.fetch(FetchDescriptor<LedgerCategory>()) {
            guard let key = category.seedKey, let update = DefaultCategories.symbolUpdates[key],
                  category.symbol == update.from else { continue }
            category.symbol = update.to
        }

        let accounts = try context.fetch(FetchDescriptor<LedgerAccount>(sortBy: [SortDescriptor(\.createdAt)]))
        if accounts.isEmpty {
            let name = locale.language.languageCode?.identifier == "tr" ? "Nakit" : "Cash"
            let cash = LedgerAccount(name: name, kind: .cash, currency: .TRY)
            cash.seedKey = cashAccountKey
            cash.createdAt = now
            context.insert(cash)
        } else if !accounts.contains(where: { $0.seedKey != nil }) {
            // Anahtar eklenmeden önce tohumlanan (ya da eski yedekten gelen) Nakit hesabı.
            accounts.first { $0.kind == .cash && $0.currency == .TRY && $0.sortIndex == 0 && ["Nakit", "Cash"].contains($0.name) }?
                .seedKey = cashAccountKey
        }

        if context.hasChanges { try context.save() }
    }
}
