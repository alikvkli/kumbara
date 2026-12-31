import CloudKit
import CoreData
import Foundation
import KumbaraData
import Observation
import SwiftData

/// Açık depo ve ona bağlı fiyat panosu. "iCloud'dan devam et" (specs/06 §10, specs/09 §1.3) depoyu uygulama
/// çalışırken iCloud eşitlemesiyle yeniden açar; iOS'ta uygulama kendini yeniden başlatamaz.
@MainActor
@Observable
final class StoreHost {
    enum Restore: Equatable {
        case idle
        /// Hesap denetleniyor ve depo açılıyor.
        case connecting
        /// Eşitleme açık, ilk indirme bekleniyor.
        case importing
        /// Kayıtlar indi.
        case found
        /// iCloud'da kayıt yok. `isSyncing`: eşitleme açıldı, sonradan gelen kayıt kendiliğinden iner.
        case empty(isSyncing: Bool)
        case noAccount
        /// `isSyncing`: eşitleme açıldı ve sistem kendisi yeniden deneyecek; değilse baştan denenebilir.
        case failed(detail: String, isSyncing: Bool)
    }

    private(set) var container: ModelContainer
    private(set) var board: PriceBoard
    /// Depo değişince artar; kök görünüm bu kimlikle baştan kurulur ki eski depodan nesne kalmasın.
    private(set) var generation = 0
    private(set) var restore: Restore = .idle

    @ObservationIgnored private var isSyncing: Bool
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    /// Son eşitleme olaylarının özeti; açılışlar arasında saklanır ki uyarı sorun çözülene kadar kalsın.
    private(set) var health: SyncHealth
    /// Eşitleme açık ama depo onunla açılamadı; yalnız yerel çalışılıyor.
    private let syncFailedToOpen: Bool

    init(container: ModelContainer, isSyncing: Bool) {
        self.container = container
        self.isSyncing = isSyncing
        let isUITesting = ProcessInfo.processInfo.arguments.contains("-ui-testing")
        syncFailedToOpen = ICloudSync.isEnabled && !isSyncing && !isUITesting
        health = isUITesting ? SyncHealth() : UserDefaults.standard.data(forKey: SettingsKey.syncHealth)
            .flatMap { try? JSONDecoder().decode(SyncHealth.self, from: $0) } ?? SyncHealth()
        board = PriceBoard(container: container)
        if isSyncing { observeCloudEvents() }
    }

    /// Kullanıcıya gösterilecek eşitleme sorunu (specs/09 §1.4).
    var syncProblem: SyncProblem? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-ui-testing") { return arguments.contains("-demo-icloud-full") ? .storageFull : nil }
        guard ICloudSync.isEnabled else { return nil }
        if let problem = health.problem() { return problem }
        return syncFailedToOpen ? .stopped : nil
    }

    /// iCloud eşitlemesini açar ve kayıtların inmesini bekler. Ayar yalnız depo gerçekten açılınca kaydedilir;
    /// başarısızlıkta yerel depo olduğu gibi kullanılmaya devam eder.
    func restoreFromICloud() async {
        guard !isSyncing, restore != .connecting else { return }
        restore = .connecting

        // UI testleri iCloud'a bağlanmaz: depo değişimi bellek içi yeni bir depoyla sınanır, sonuç "kayıt yok"tur.
        if ProcessInfo.processInfo.arguments.contains("-ui-testing") {
            do {
                let fresh = try KumbaraContainer.make(inMemory: true)
                try LedgerSeeder.seedIfNeeded(fresh.mainContext)
                open(fresh)
                restore = .empty(isSyncing: false)
            } catch {
                restore = .failed(detail: error.localizedDescription, isSyncing: false)
            }
            return
        }

        do {
            let cloud = CKContainer(identifier: KumbaraContainer.cloudContainer)
            guard try await cloud.accountStatus() == .available else {
                restore = .noAccount
                return
            }
            guard try await Self.hasSyncedBefore(cloud) else {
                restore = .empty(isSyncing: false)
                return
            }
            if container.mainContext.hasChanges { try container.mainContext.save() }
            // Olaylar depo açılırken gelmeye başlar; dinleyici önce kurulur.
            observeCloudEvents()
            let synced = try KumbaraContainer.make(iCloudSync: true)
            isSyncing = true
            UserDefaults.standard.set(true, forKey: ICloudSync.enabledKey)
            restore = .importing
            open(synced)
        } catch {
            if !isSyncing { stopObserving() }
            restore = .failed(detail: error.localizedDescription, isSyncing: false)
        }
    }

    /// Bu hesapta Kumbara hiç eşitlendi mi. Eşitlemenin kendi istekleri düşük önceliklidir ve sistem onları
    /// bir dakikaya kadar bekletebilir; boş hesapta bunu beklememek için kayıt alanı önce doğrudan sorulur.
    private static func hasSyncedBefore(_ cloud: CKContainer) async throws -> Bool {
        let configuration = CKOperation.Configuration()
        configuration.qualityOfService = .userInitiated
        configuration.timeoutIntervalForResource = 20
        let zone = CKRecordZone.ID(zoneName: "com.apple.coredata.cloudkit.zone")
        do {
            _ = try await cloud.privateCloudDatabase.configuredWith(configuration: configuration) { database in
                try await database.recordZone(for: zone)
            }
            return true
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            return false
        }
    }

    private func open(_ new: ModelContainer) {
        container = new
        board = PriceBoard(container: new)
        generation += 1
    }

    // MARK: - CloudKit olayları

    private func observeCloudEvents() {
        stopObserving()
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.endDate != nil else { return }
            let type = event.type
            let error: (any Error)? = event.succeeded ? nil : (event.error ?? CocoaError(.coreData))
            MainActor.assumeIsolated {
                self?.updateHealth(type, error: error)
                if type != .export { self?.finished(isImport: type == .import, failure: error?.localizedDescription) }
            }
        }
    }

    private func stopObserving() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    private func updateHealth(_ type: NSPersistentCloudKitContainer.EventType, error: (any Error)?) {
        health.record(type == .export ? .upload : .download, error: error)
        UserDefaults.standard.set(try? JSONEncoder().encode(health), forKey: SettingsKey.syncHealth)
        // Sorun çözülünce, bir sonraki sorun Özet'te yeniden görünebilsin.
        if health.problem() == nil { UserDefaults.standard.removeObject(forKey: SettingsKey.syncProblemSeen) }
    }

    /// Hata sonrası sistem yeniden dener; sonradan gelen başarılı indirme önceki sonucun yerine geçer.
    private func finished(isImport: Bool, failure: String?) {
        // Yalnız Başlarken'den açılan ilk indirme beklenirken; sonraki olaylar `health`tedir.
        guard restore != .idle, restore != .found else { return }
        if let failure {
            restore = .failed(detail: failure, isSyncing: true)
            return
        }
        guard isImport else { return }
        let context = ModelContext(container)
        // Bu cihazın tohumları inenlerle hemen birleşir; ekran çift kategori ve hesapla açılmasın.
        try? SeedMerger.merge(context)
        try? RecurringMerger.merge(context)
        if (try? LedgerSeeder.hasUserRecords(context)) == true {
            restore = .found
        } else {
            restore = .empty(isSyncing: true)
        }
    }
}
