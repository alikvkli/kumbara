import Combine
import CoreData
import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

@main
struct KumbaraApp: App {
    @State private var router = AppRouter()
    @State private var host: StoreHost
    @State private var capture: CaptureSession
    @State private var lock = AppLock()
    #if os(macOS)
    @AppStorage("menubar.enabled") private var showsMenuBar = true
    #endif
    /// Depo açılamadıysa nedeni; kurtarma ekranı gösterilir (specs/09 §0).
    private var storeFailure: String?

    init() {
        // UI testleri her çalıştırmada boş, bellek içi bir depoyla başlar.
        // `-demo-data` örnek veriyi yükler (ekran görüntüleri); yalnız bellek içi depoda.
        let arguments = ProcessInfo.processInfo.arguments
        let isUITesting = arguments.contains("-ui-testing")
        // Açılış sırası: iCloud açıksa önce onunla; olmazsa yalnız yerel; o da olmazsa kurtarma ekranı.
        // Uygulama hiçbir durumda veri silmez ya da açıklamasız kapanmaz.
        var failure: (any Error)?
        var opened: ModelContainer?
        var isSyncing = false
        let attempts = isUITesting ? [false] : (ICloudSync.isEnabled ? [true, false] : [false])
        for sync in attempts where opened == nil {
            do {
                let candidate = try KumbaraContainer.make(inMemory: isUITesting, iCloudSync: sync)
                try LedgerSeeder.seedIfNeeded(candidate.mainContext)
                // Birleştirme başarısız olursa açılış engellenmez; sonraki turda yeniden denenir.
                try? SeedMerger.merge(candidate.mainContext)
                opened = candidate
                isSyncing = sync
            } catch {
                failure = error
            }
        }
        let container: ModelContainer
        if let opened {
            container = opened
            if isUITesting, arguments.contains("-demo-data") {
                try? DemoData.load(into: opened.mainContext)
            }
        } else {
            // Kurtarma ekranı çalışsın diye boş, bellek içi bir depo; kullanıcının dosyalarına dokunulmaz.
            container = (try? KumbaraContainer.make(inMemory: true))!
            storeFailure = failure.map { String(describing: $0) } ?? "?"
        }
        _host = State(initialValue: StoreHost(container: container, isSyncing: isSyncing))
        _capture = State(initialValue: CaptureSession(inbox: Self.makeInbox(arguments: arguments)))
    }

    /// UI testlerinde App Group yerine boş bir geçici klasör kullanılır; `-demo-inbox` örnek fişi
    /// paylaş uzantısı yazmış gibi bırakır (uçtan uca REQ-C2 testi).
    private static func makeInbox(arguments: [String]) -> CaptureInbox? {
        guard arguments.contains("-ui-testing") else { return CaptureInbox.shared() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("UITestInbox", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        let inbox = CaptureInbox(directory: directory)
        if arguments.contains("-demo-inbox"),
           let url = Bundle.main.url(forResource: "DemoReceipt", withExtension: "jpg"),
           let data = try? Data(contentsOf: url) {
            _ = try? inbox.deposit(data, fileExtension: "jpg")
        }
        return inbox
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            // CaptureEntry ortamdan CaptureSession okur: ortam değerleri yalnız içeriye akar, bu yüzden
            // değiştirici `.environment` çağrılarının İÇİNDE kalmalı (dışında kalırsa açılışta çöker).
            if let storeFailure {
                StoreRecoveryView(detail: storeFailure)
            } else {
            RootView()
                .id(host.generation)
                .modifier(SetupGate())
                .modifier(CaptureEntry())
                .modifier(AppLockGate())
                .environment(lock)
                .environment(router)
                .environment(host)
                .environment(host.board)
                .environment(capture)
            }
        }
        .modelContainer(host.container)
        #if os(macOS)
        .commands { KumbaraCommands(router: router, capture: capture) }
        #endif
        #if os(iOS)
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) { [host] in
            await host.board.refresh()
            await MainActor.run { BackgroundRefresh.schedule() }
        }
        #endif

        #if os(macOS)
        // SwiftUI bağlamaya aynı değeri her turda geri yazar; @AppStorage bunu değişiklik sayıp sahneyi yeniden
        // çizdirir ve döngü hiç bitmez (%100 işlemci, artan bellek). Bu yüzden yalnız farklı değer yazılır.
        MenuBarExtra(isInserted: Binding(get: { showsMenuBar }, set: { if $0 != showsMenuBar { showsMenuBar = $0 } })) {
            MenuBarContent(router: router, capture: capture)
                .environment(host.board)
        } label: {
            MenuBarLabel().environment(host.board)
        }

        Settings {
            NavigationStack {
                SettingsView()
            }
            .frame(minWidth: 480, minHeight: 420)
            .modelContainer(host.container)
            .environment(host)
            .environment(host.board)
            .environment(lock)
        }
        #endif
    }
}

/// Platforma göre kök gezinme (specs/06 §6.1, §7).
struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(CaptureSession.self) private var capture
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @Environment(PriceBoard.self) private var board

    var body: some View {
        Group {
            #if os(iOS)
            RootTabView()
            #else
            RootSplitView()
            #endif
        }
        // Ön plandayken fiyatlar 60 sn'de bir yenilenir; arka plana geçince görev iptal olur (REQ-M2).
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await board.runWhileActive()
        }
        // Bütçe eşikleri her kayıttan sonra değerlendirilir (REQ-B2); kaydı hangi ekran yapmış olursa olsun.
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            BudgetMonitor.shared.check(context)
            InsightMonitor.check(context)
            WidgetPublisher.publish(context: context, board: board)
        }
        // Widget, Denetim Merkezi ve menü çubuğu bağlantıları: kumbara://add, scan, budget, portfolio, market.
        .onOpenURL { url in DeepLink(url: url)?.open(router: router, capture: capture) }
        // Widget'lar ve menü çubuğu yeni fiyatla güncellenir (specs/09 §4).
        .onChange(of: board.lastSuccess) { _, _ in WidgetPublisher.publish(context: context, board: board) }
        .onAppear {
            BudgetMonitor.shared.start()
            BudgetMonitor.shared.onLink = { link in
                link.open(router: router, capture: capture)
                BudgetMonitor.shared.pendingLink = nil
            }
            if let link = BudgetMonitor.shared.pendingLink { BudgetMonitor.shared.onLink?(link) }
        }
        // iCloud'dan inen mükerrer tohum kayıtları birleşir (specs/09 §1.1). Ayrı bağlam: açık bir
        // düzenleyicinin kaydedilmemiş değişiklikleri kazara kaydedilmesin.
        .onReceive(NotificationCenter.default.publisher(for: .NSPersistentStoreRemoteChange)
            .debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in
            guard ICloudSync.isEnabled else { return }
            let background = ModelContext(context.container)
            try? SeedMerger.merge(background)
            try? RecurringMerger.merge(background)
        }
        // Vadesi gelen tekrarlar taslak olur ve sıradaki vadelerin hatırlatması kurulur (REQ-L7).
        .onChange(of: scenePhase, initial: true) { _, phase in
            #if os(iOS)
            if phase == .background { BackgroundRefresh.schedule() }
            #endif
            guard phase == .active else { return }
            let background = ModelContext(context.container)
            if ICloudSync.isEnabled {
                try? SeedMerger.merge(background)
                try? RecurringMerger.merge(background)
            }
            let store = RecurringStore(context: context)
            _ = try? store.generateDrafts()
            if let rules = try? store.rules() { Reminders.schedule(rules) }
            // Tarihi gelen taksitler kesinleşir; kart son ödeme hatırlatmaları kurulur (REQ-L8, L9).
            _ = try? InstallmentStore(context: context).postDue()
            if let accounts = try? context.fetch(FetchDescriptor<LedgerAccount>()) { Reminders.scheduleCardDue(accounts, context: context) }
            // Aylık rapor bildirimi ve abonelik zamları (specs/10 §1, §2).
            Reminders.scheduleMonthlyReport(enabled: UserDefaults.standard.object(forKey: SettingsKey.reportNotification) as? Bool ?? true)
            InsightMonitor.check(context)
            Reminders.schedulePlans((try? PlanStore(context: context).plans()) ?? [])
            RentReminders.schedule((try? RentStore(context: context).contracts()) ?? [])
            Reminders.scheduleLoans((try? LoanStore(context: context).loans()) ?? [], context: context)
        }
    }
}

/// Uygulama dışından gelen bağlantılar (specs/09 §4).
enum DeepLink: String {
    case add, scan, budget, portfolio, market
    /// Kapanan ayın raporu (specs/10 §1): rapor bildirimine dokununca.
    case report
    /// Ödemeler sekmesi (yaklaşan ödemeler widget'ı).
    case calendar
    /// Birikim planı hatırlatması: plan alımını hazırla (specs/10 §7).
    case plan

    static let scheme = "kumbara"

    init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host(), let link = DeepLink(rawValue: host) else { return nil }
        self = link
    }

    var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    @MainActor
    func open(router: AppRouter, capture: CaptureSession) {
        switch self {
        case .add: router.isPresentingQuickAdd = true
        case .scan:
            #if os(iOS)
            capture.requestedSource = .camera
            #else
            capture.requestedSource = .files
            #endif
        case .budget:
            router.show(.summary)
            router.isPresentingBudget = true
        case .portfolio: router.show(.portfolio)
        case .market: router.isPresentingMarket = true
        case .report:
            router.show(.summary)
            router.reportMonth = LedgerMonth(containing: .now, calendar: .current).previous
        case .calendar: router.show(.payments)
        case .plan:
            router.show(.portfolio)
            router.planToBuy = BudgetMonitor.shared.pendingPlanID
        }
    }
}
