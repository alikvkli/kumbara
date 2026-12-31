#if os(iOS)
import KumbaraCore
import SwiftUI

/// Birikim'deki piyasa satırı (REQ-X8, specs/06 §6.1). Dokununca piyasa sayfası açılır.
/// Fiyat değişiminde yalnız sistemin rakam geçişi; yanıp sönme yok (specs/06 §5).
struct MarketTickerRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(PriceBoard.self) private var board
    @Environment(AppRouter.self) private var router
    @AppStorage(SettingsKey.priceKind) private var priceKind: PriceKind = .bid

    /// Fiyatı gelmeyen kalem "—" diye durmaz, gizlenir; hiçbiri gelmediyse hepsi yer tutucuyla kalır.
    private var assets: [AssetCode] {
        let available = PriceBoard.tickerAssets.filter { board.quote($0) != nil }
        return available.isEmpty ? PriceBoard.tickerAssets : available
    }

    var body: some View {
        Button {
            router.isPresentingMarket = true
        } label: {
            HStack {
                // AX yazı boyutlarında fiyatlar alt alta; rakam kesilmez (specs/06 §4).
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) { items }
                } else {
                    HStack(spacing: 14) { items }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.subheadline)
            .monospacedDigit()
            .lineLimit(1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Piyasa fiyatları"))
        .accessibilityHint(Text("Tüm fiyatları göster"))
    }

    private var items: some View {
        ForEach(assets, id: \.self) { asset in
            TickerItem(title: asset.shortName, quote: board.quote(asset), priceKind: priceKind,
                       isStale: board.freshness(of: asset) == .stale || board.isOffline)
        }
    }
}

private struct TickerItem: View {
    let title: String
    let quote: Quote?
    let priceKind: PriceKind
    let isStale: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: title).foregroundStyle(.secondary)
            if let quote {
                let value = quote.price(priceKind)
                Text(verbatim: value.formattedNumber(locale: locale, fractionDigits: value >= 1000 ? 0...0 : 2...2))
                    .contentTransition(.numericText(value: (value as NSDecimalNumber).doubleValue))
                    .animation(.default, value: value)
                    .foregroundStyle(isStale ? Color.secondary : Color.primary)
            } else {
                Text(verbatim: "—")
            }
        }
    }
}
#endif
