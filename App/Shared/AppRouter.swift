import Foundation
import SwiftUI
import KumbaraCore
import Observation

/// Uygulama bölümleri. iOS'ta sekme, macOS'ta kenar çubuğu öğesi (specs/06 §6.1, §7).
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case summary, ledger, payments, portfolio

    var id: Self { self }

    var systemImage: String {
        switch self {
        case .summary: "house"
        case .ledger: "arrow.up.arrow.down"
        case .payments: "calendar"
        case .portfolio: "chart.line.uptrend.xyaxis"
        }
    }
}

/// Gezinme ve global eylemlerin tek kaynağı; menü komutları (macOS) ve araç çubuğu (iOS)
/// aynı durumu değiştirir.
@MainActor
@Observable
final class AppRouter {
    enum Destination: Hashable {
        case section(AppSection)
        case search
        case inbox
        /// Yalnız macOS kenar çubuğunda; iOS'ta Ayarlar, Özet'ten açılır.
        case settings
    }

    var destination: Destination = .section(.summary)
    /// Özet'te ve Özet › Bütçe'de bakılan ay (nil = içinde bulunulan ay).
    var selectedMonth: LedgerMonth?
    var isPresentingQuickAdd = false
    var isPresentingTradeEditor = false
    var isPresentingMarket = false
    /// macOS denetçisi için tablodaki tekil seçim.
    var selectedTransactionID: UUID?
    /// Gelir kaydedildi; hızlı ekleme kapanınca "birikime ayıralım mı?" sorulur (REQ-P10).
    var pendingSavingsSplit: Decimal?
    var savingsSplit: SavingsSplitRequest?
    /// Özet'te açılacak aylık rapor (rapor bildirimi, specs/10 §1).
    var reportMonth: LedgerMonth?
    /// Özet › Bütçe (bütçe widget'ı ve bildirimi, "Günde" rakamı).
    var isPresentingBudget = false
    /// Birikim planı hatırlatmasına dokunuldu: bu planın alım formu açılır.
    var planToBuy: UUID?

    #if os(macOS)
    /// Menü çubuğundan açılan sayfa (specs/06 §7).
    var page: MenuPage?
    var showsInspector = false
    /// Her gezinmede değişir; ayrıntı yığını baştan kurulur, açık alt sayfa kalmaz.
    private(set) var navigationID = 0
    /// Aynı bölümde köke dönünce değişir. Açık alt sayfayı yığın değil NavigationSplitView tutuyor; yalnız
    /// yığını yenilemek onu kapatmıyor. Bölüm değişince seçim değiştiği için kendiliğinden kapanır.
    private(set) var splitID = 0

    func go(to destination: Destination) {
        if self.destination == destination { splitID += 1 }
        self.destination = destination
        page = nil
        isPresentingBudget = false
        reportMonth = nil
        navigationID += 1
    }

    func show(_ section: AppSection) { go(to: .section(section)) }

    func open(_ page: MenuPage) {
        go(to: page.destination)
        afterNavigation { $0.page = page }
    }

    /// Yeni yığın kurulduktan sonra çalışır: alt sayfa aynı turda verilince önceki sayfa ekranda kalıyordu.
    /// Bu arada başka yere gidildiyse yapılmaz.
    private func afterNavigation(_ action: @escaping (AppRouter) -> Void) {
        let target = navigationID
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            if navigationID == target { action(self) }
        }
    }

    func searchLedger() {
        if destination != .section(.ledger) || page != nil { show(.ledger) }
        MainWindow.focusSearch()
    }
    #else
    func show(_ section: AppSection) { destination = .section(section) }

    private func afterNavigation(_ action: (AppRouter) -> Void) { action(self) }
    #endif

    /// Özet › Bütçe.
    func openBudget() {
        show(.summary)
        afterNavigation { $0.isPresentingBudget = true }
    }

    /// Özet'in üstünde bir ayın raporu.
    func openReport(_ month: LedgerMonth) {
        show(.summary)
        afterNavigation { $0.reportMonth = month }
    }

    /// Router'a bağlanan Binding; yalnız değer değişince yazar.
    ///
    /// @Observable, aynı değerin yazılmasını da değişiklik sayar. SwiftUI gezinti sırasında
    /// navigationDestination(isPresented:/item:) bağlamasına aynı değeri tekrar yazınca okuyan görünüm
    /// yeniden çiziliyor, hedef yeniden kuruluyor ve yine yazılıyordu: Özet'ten açılan sayfada uygulama
    /// hiç boşa çıkmıyordu (PaymentsUITests).
    func binding<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppRouter, Value>) -> Binding<Value> {
        #if os(macOS)
        // Kapanan eski yığın, bağlamasına son kez nil/false yazar; menüden yeni açılan sayfayı silmesin.
        let owner = navigationID
        return Binding(get: { self[keyPath: keyPath] },
                       set: { newValue in
                           if self.navigationID == owner, self[keyPath: keyPath] != newValue { self[keyPath: keyPath] = newValue }
                       })
        #else
        Binding(get: { self[keyPath: keyPath] },
                set: { newValue in if self[keyPath: keyPath] != newValue { self[keyPath: keyPath] = newValue } })
        #endif
    }

    /// Hızlı ekleme sayfası kapanınca çağrılır; iki sayfa üst üste açılmasın diye sıralı.
    func presentPendingSavingsSplit() {
        guard let income = pendingSavingsSplit else { return }
        pendingSavingsSplit = nil
        savingsSplit = SavingsSplitRequest(income: income)
    }
}

struct SavingsSplitRequest: Identifiable {
    let id = UUID()
    let income: Decimal
}
