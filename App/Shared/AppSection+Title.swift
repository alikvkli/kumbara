import SwiftUI

extension AppSection {
    var title: LocalizedStringKey {
        switch self {
        case .summary: "Özet"
        case .ledger: "İşlemler"
        case .payments: "Ödemeler"
        case .portfolio: "Birikim"
        }
    }

    @MainActor @ViewBuilder
    var rootView: some View {
        switch self {
        case .summary: SummaryView()
        case .ledger: LedgerView()
        case .payments: PaymentsView()
        case .portfolio: PortfolioView()
        }
    }
}
