#if os(macOS)
import AppKit
import KumbaraCore
import SwiftUI

/// Menü çubuğundan doğrudan açılan sayfalar. Ait olduğu ekranın üstünde açılır; geri düğmesi oraya döner.
enum MenuPage: String, Hashable, Identifiable {
    case reports, cardPayments, loans, people, subscriptions, rent
    case priceAlerts, accounts, categories, recurring, export, nearby, about

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .reports: "Aylık raporlar"
        case .cardPayments: "Kart ödemeleri"
        case .loans: "Krediler"
        case .people: "Alacak ve borçlar"
        case .subscriptions: "Abonelikler"
        case .rent: "Kira artışı"
        case .priceAlerts: "Fiyat alarmları"
        case .accounts: "Hesaplar"
        case .categories: "Kategoriler"
        case .recurring: "Tekrarlayan işlemler"
        case .export: "Dışa aktar ve yedekle"
        case .nearby: "Yakındaki cihazla eşitle"
        case .about: "Kumbara: gizlilik ve veri kaynakları"
        }
    }

    var systemImage: String {
        switch self {
        case .reports: "doc.text"
        case .cardPayments: "creditcard"
        case .loans: "building.columns"
        case .people: "person.2"
        case .subscriptions: "repeat"
        case .rent: "house"
        case .priceAlerts: "bell"
        case .accounts: "wallet.bifold"
        case .categories: "tag"
        case .recurring: "arrow.triangle.2.circlepath"
        case .export: "externaldrive"
        case .nearby: "laptopcomputer.and.iphone"
        case .about: "info.circle"
        }
    }

    /// Sayfanın üstünde açıldığı ekran.
    var destination: AppRouter.Destination {
        switch self {
        case .reports: .section(.summary)
        case .cardPayments, .loans, .people, .subscriptions, .rent: .section(.payments)
        case .priceAlerts, .accounts, .categories, .recurring, .export, .nearby, .about: .settings
        }
    }

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .reports: ReportsListView()
        case .cardPayments: CardPaymentsView()
        case .loans: LoansView()
        case .people: PeopleView()
        case .subscriptions: SubscriptionsView()
        case .rent: RentContractsView()
        case .priceAlerts: PriceAlertsView()
        case .accounts: AccountsView()
        case .categories: CategoriesView()
        case .recurring: RecurringRulesView()
        case .export: DataExchangeView()
        case .nearby: NearbySyncView()
        case .about: AboutView()
        }
    }
}

/// Ana pencere: menü komutları pencere kapalı ya da küçültülmüşken de çalışsın diye önce o öne gelir.
@MainActor
enum MainWindow {
    static let sceneID = "main"

    private static var window: NSWindow? {
        NSApp.windows.first {
            ($0.isVisible || $0.isMiniaturized) && $0.identifier?.rawValue.hasPrefix(sceneID) == true
        }
    }

    /// Pencerede açık bir form varsa eylem yapılmaz: yarım kalan kayıt kaybolmasın, iki form üst üste binmesin.
    static func perform(openWindow: OpenWindowAction, _ action: () -> Void) {
        NSApp.activate()
        guard let window else {
            openWindow(id: sceneID)
            action()
            return
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        guard window.attachedSheet == nil else {
            NSSound.beep()
            return
        }
        action()
    }

    /// Araç çubuğundaki arama alanına geçer. Alan bölümle birlikte geldiğinden görünmesi kısa süre beklenir.
    static func focusSearch() {
        Task {
            for _ in 0..<20 {
                let items = window?.toolbar?.items ?? []
                if let search = items.lazy.compactMap({ $0 as? NSSearchToolbarItem }).first {
                    search.beginSearchInteraction()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}

/// Menü çubuğu komutları ve klavye kısayolları (specs/06 §7).
struct KumbaraCommands: Commands {
    let router: AppRouter
    let capture: CaptureSession
    let board: PriceBoard
    let lock: AppLock
    /// Kurtarma ekranında komutların açacağı bir şey yoktur.
    let isAvailable: Bool
    @Environment(\.openWindow) private var openWindow

    private var isBlocked: Bool { lock.isLocked || !isAvailable }
    private var currentMonth: LedgerMonth { LedgerMonth(containing: .now, calendar: .current) }
    private var showsMonth: Bool { router.destination == .section(.summary) }

    var body: some Commands {
        SidebarCommands()
        CommandGroup(replacing: .appSettings) {
            item("Ayarlar…", "gearshape") { router.go(to: .settings) }
                .keyboardShortcut(",")
                .disabled(isBlocked)
        }
        CommandGroup(replacing: .newItem) {
            Group {
                item("Yeni işlem", "plus") { router.isPresentingQuickAdd = true }
                    .keyboardShortcut("n")
                item("Yeni alım/satım", "arrow.left.arrow.right") { router.isPresentingTradeEditor = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                item("Fiş aç…", "doc.viewfinder") { capture.requestedSource = .files }
                    .keyboardShortcut("o")
                Divider()
                page(.export)
                page(.nearby)
            }
            .disabled(isBlocked)
        }
        CommandGroup(after: .textEditing) {
            item("İşlemlerde ara", "magnifyingglass") {
                router.searchLedger()
            }
            .keyboardShortcut("f")
            .disabled(isBlocked)
        }
        CommandGroup(before: .sidebar) {
            Group {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                    item(section.title, section.systemImage) { router.show(section) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
                item("Gelen fişler", "tray") { router.go(to: .inbox) }
                    .keyboardShortcut("5")
                Divider()
                Group {
                    item("Önceki ay", "chevron.left") { move(to: (router.selectedMonth ?? currentMonth).previous) }
                        .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    item("Sonraki ay", "chevron.right") { move(to: (router.selectedMonth ?? currentMonth).next) }
                        .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                        .disabled(router.selectedMonth == nil)
                    item("Bu ay", "calendar") { router.selectedMonth = nil }
                        .keyboardShortcut("t")
                        .disabled(router.selectedMonth == nil)
                }
                .disabled(!showsMonth)
                Divider()
                item("Ayrıntılar paneli", "sidebar.right") {
                    // Panel tablodaki seçimi gösterir; başka ekrandayken önce İşlemler açılır.
                    if router.destination == .section(.ledger) {
                        router.showsInspector.toggle()
                    } else {
                        router.show(.ledger)
                        router.showsInspector = true
                    }
                }
                    .keyboardShortcut("i", modifiers: [.command, .option])
            }
            .disabled(isBlocked)
            Divider()
        }
        CommandMenu("Git") {
            Group {
                item("Bütçe", "chart.pie") { router.openBudget() }
                    .keyboardShortcut("b")
                page(.reports).keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                page(.cardPayments).keyboardShortcut("k", modifiers: [.command, .shift])
                page(.loans)
                page(.people)
                page(.subscriptions)
                page(.rent)
                Divider()
                item("Piyasa fiyatları", "chart.bar.xaxis") { router.isPresentingMarket = true }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                page(.priceAlerts)
                Divider()
                page(.accounts)
                page(.categories)
                page(.recurring)
            }
            .disabled(isBlocked)
            Divider()
            Button("Fiyatları yenile", systemImage: "arrow.clockwise") { Task { await board.refresh() } }
                .keyboardShortcut("r")
        }
        // Sistemin "Kumbara Yardım" öğesi boş bir uyarı açıyordu.
        CommandGroup(replacing: .help) {
            page(.about).disabled(isBlocked)
        }
    }

    private func item(_ title: LocalizedStringKey, _ systemImage: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: systemImage) { MainWindow.perform(openWindow: openWindow, action) }
    }

    private func page(_ page: MenuPage) -> some View {
        item(page.title, page.systemImage) { router.open(page) }
    }

    /// İçinde bulunulan ay `nil` ile gösterilir; geleceğe gidilmez.
    private func move(to month: LedgerMonth) {
        router.selectedMonth = month >= currentMonth ? nil : month
    }
}
#endif
