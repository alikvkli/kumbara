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

    func show(_ section: AppSection) { destination = .section(section) }

    /// Router'a bağlanan Binding; yalnız değer değişince yazar.
    ///
    /// @Observable, aynı değerin yazılmasını da değişiklik sayar. SwiftUI gezinti sırasında
    /// navigationDestination(isPresented:/item:) bağlamasına aynı değeri tekrar yazınca okuyan görünüm
    /// yeniden çiziliyor, hedef yeniden kuruluyor ve yine yazılıyordu: Özet'ten açılan sayfada uygulama
    /// hiç boşa çıkmıyordu (PaymentsUITests).
    func binding<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppRouter, Value>) -> Binding<Value> {
        Binding(get: { self[keyPath: keyPath] },
                set: { newValue in if self[keyPath: keyPath] != newValue { self[keyPath: keyPath] = newValue } })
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
