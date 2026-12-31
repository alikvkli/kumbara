import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// Birikim (REQ-P3…P8; T2.5, T2.6). Değer varsayılan olarak bozdurma fiyatıyla (D6);
/// hangi fiyatla hesaplandığı her zaman yazar (C6).
struct PortfolioView: View {
    @Query(sort: \AssetTrade.date) private var records: [AssetTrade]
    @Query private var customAssets: [CustomAsset]
    @Environment(PriceBoard.self) private var board
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @AppStorage(SettingsKey.priceKind) private var priceKind: PriceKind = .bid
    @AppStorage(SettingsKey.costMethod) private var costMethod: CostMethod = .averageCost

    var body: some View {
        Group {
            if records.isEmpty {
                ContentUnavailableView {
                    Label("Birikim yok", systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text("Altın, döviz veya kripto alımını kaydet; ortalama maliyetini ve bozdurma değerini burada gör.")
                } actions: {
                    Button("Alım ekle") { router.isPresentingTradeEditor = true }
                    #if os(iOS)
                    // Fiyatlara iOS'ta yalnız buradan ulaşılır; birikimi olmayan da görebilsin.
                    Button("Piyasa fiyatları") { router.isPresentingMarket = true }
                    #endif
                }
            } else {
                content
            }
        }
        .navigationTitle("Birikim")
        // Birikim planı hatırlatmasından: alım formu planla dolu (specs/10 §7).
        .sheet(isPresented: Binding(get: { router.planToBuy != nil }, set: { if !$0 { router.planToBuy = nil } })) {
            if let id = router.planToBuy,
               let rule = (try? PlanStore(context: context).plans())?.first(where: { $0.id == id })?.rule {
                TradeEditor(mode: .create(rule.asset),
                            preset: .init(target: rule.target, goalID: rule.goalID, note: String(localized: "Birikim planı")))
            }
        }
        .navigationDestination(for: AssetCode.self) { asset in
            PositionDetailView(asset: asset)
        }
    }

    private var trades: [Trade] { records.compactMap(\.trade) }

    private var positions: [Position] {
        Dictionary(grouping: trades, by: \.asset)
            .compactMap { try? Position(asset: $0.key, trades: $0.value, method: costMethod) }
    }

    private func customName(_ asset: AssetCode) -> String? {
        guard case .custom(let id) = asset else { return nil }
        return customAssets.first { $0.id.uuidString == id }?.name
    }

    private var content: some View {
        let open = positions.filter(\.isOpen)
        let closed = positions.filter { !$0.isOpen && $0.realizedPnL != 0 }
        let rows = open.map { position in
            Holding(position: position,
                    valuation: board.quote(position.asset).map { Valuation(position: position, quote: $0, priceKind: priceKind) })
        }
        .sorted { ($0.valuation?.value ?? 0) > ($1.valuation?.value ?? 0) }
        let priced = rows.compactMap(\.valuation)
        let total = priced.reduce(Decimal(0)) { $0 + $1.value }
        let cost = rows.filter { $0.valuation != nil }.reduce(Decimal(0)) { $0 + $1.position.costBasis }
        let unrealized = total - cost
        let realized = positions.reduce(Decimal(0)) { $0 + $1.realizedPnL }
        let unpricedCount = rows.filter { $0.valuation == nil }.count
        let usdBenchmark = Dictionary(grouping: trades.filter { asset in open.contains { $0.asset == asset.asset } }, by: \.asset)
            .values.reduce(Decimal?(0)) { sum, trades in
                guard let sum, let usd = board.quote(.fx(.USD))?.price(priceKind),
                      let value = RealReturn.usdBenchmark(trades: trades, usdTRYNow: usd) else { return nil }
                return sum + value
            }
        let newest = open.compactMap { board.quote($0.asset) }.filter { $0.source != .manual }.max { $0.asOf < $1.asOf }

        return ScreenList {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HeroAmount(money: Money(total, .TRY))
                    if cost > 0 {
                        PnLText(amount: unrealized, ratio: unrealized / cost)
                            .font(.headline)
                    }
                    QuoteProvenance(quote: newest, priceKind: priceKind,
                                    freshness: newest.map { Freshness.evaluate(asOf: $0.asOf, now: .now, calendar: .current) },
                                    isOffline: board.isOffline)
                    if cost > 0 {
                        Text("Yatırdığın \(Money(cost, .TRY).formatted(locale: locale, fractionDigits: 0))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
            } footer: {
                if unpricedCount > 0 {
                    Text("\(unpricedCount) varlığın fiyatı henüz yok; toplama dahil değil.")
                        .foregroundStyle(.orange)
                }
            }

            #if os(iOS)
            Section { MarketTickerRow() }
            #endif

            // Küçük ve dokunuşsuz grafik: üstünden kaydırınca liste takılmaz. Aralık, değer okuma ve
            // karşılaştırmalar ayrıntıda.
            Section {
                NavigationLink {
                    PortfolioPerformanceView(trades: trades, priceKind: priceKind, total: total,
                                             figures: PortfolioFigures(
                                                cost: cost,
                                                usdDifference: usdBenchmark.flatMap { $0 > 0 && total > 0 ? total - $0 : nil },
                                                usdBenchmark: usdBenchmark,
                                                realized: realized))
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Son 3 ay")
                        PortfolioChart(trades: trades, priceKind: priceKind, range: .threeMonths, current: total, isCompact: true)
                    }
                }
                .accessibilityIdentifier("portfolio.performance")
            }

            Section("Varlıklar") {
                ForEach(rows) { row in
                    NavigationLink(value: row.position.asset) {
                        PositionRow(position: row.position, valuation: row.valuation,
                                    name: row.position.asset.displayName(customName: customName(row.position.asset)))
                    }
                }
            }

            // Varlıklar ekranın asıl içeriği; hedef ve planlar onların, kapananlar en altta.
            GoalsSection()
            PlansSection()

            if !closed.isEmpty {
                Section("Kapanan") {
                    ForEach(closed, id: \.asset) { position in
                        NavigationLink(value: position.asset) {
                            LabeledContent {
                                Text(verbatim: Money(position.realizedPnL, .TRY).formatted(locale: locale, sign: .always))
                                    .monospacedDigit()
                                    .foregroundStyle(position.realizedPnL >= 0 ? Color.green : Color.red)
                            } label: {
                                Text(verbatim: position.asset.displayName(customName: customName(position.asset)))
                            }
                        }
                    }
                }
            }
        }
        .refreshable { await board.refresh() }
    }
}

private struct Holding: Identifiable {
    let position: Position
    let valuation: Valuation?
    var id: AssetCode { position.asset }
}

/// Kâr/zarar: işaret + renk + yüzde (REQ-X7: renk tek başına anlam taşımaz).
struct PnLText: View {
    let amount: Decimal
    let ratio: Decimal?
    @Environment(\.locale) private var locale

    var body: some View {
        let arrow = amount > 0 ? "▲" : (amount < 0 ? "▼" : "")
        HStack(spacing: 6) {
            Text(verbatim: "\(arrow) \(Money(amount, .TRY).formatted(locale: locale, sign: .always))")
            if let ratio {
                Text(verbatim: ratio.formattedPercent(locale: locale, fractionDigits: 2, sign: .always))
                    .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .foregroundStyle(amount > 0 ? Color.green : (amount < 0 ? Color.red : Color.primary))
    }
}

private struct PositionRow: View {
    let position: Position
    let valuation: Valuation?
    let name: String
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: name).lineLimit(1)
                    Spacer(minLength: 8)
                    if let valuation {
                        Text(verbatim: Money(valuation.value, .TRY).formatted(locale: locale, fractionDigits: 0))
                            .monospacedDigit()
                    } else {
                        Text("fiyat yok").foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let valuation {
                        PnLText(amount: valuation.unrealizedPnL, ratio: nil)
                            .font(.footnote)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let quantity = position.asset.formatQuantity(position.quantity, locale: locale)
        let average = position.averageCost.map { position.asset.formatPrice($0, locale: locale) } ?? "—"
        return String(localized: "\(quantity) \(position.asset.unitLabel) · ort. \(average)")
    }
}
