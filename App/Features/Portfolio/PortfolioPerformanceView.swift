import Charts
import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// Birikim › Gelişim: aralık seçilebilen grafik ve karşılaştırmalar (specs/06 §10). Birikim'in kendisi
/// yalnız "ne kadar oldu, neyim var" sorusuna cevap verir.
struct PortfolioPerformanceView: View {
    let trades: [Trade]
    let priceKind: PriceKind
    let total: Decimal
    let figures: PortfolioFigures
    @State private var range: ChartRange = .threeMonths

    var body: some View {
        ScreenList {
            Section {
                figures
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
            }
            Section {
                PortfolioChart(trades: trades, priceKind: priceKind, range: range, current: total)
                Picker("Aralık", selection: $range) {
                    ForEach(ChartRange.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } footer: {
                Text("Dolara göre: aynı günlerde dolar alsaydın olacak tutarla fark. Gerçekleşen: sattıklarından kalan kâr ya da zarar.")
            }
        }
        .navigationTitle("Gelişim")
    }
}

/// Üç rakam: yatırdığın, dolara göre fark, gerçekleşen kâr/zarar.
/// Olmayan rakam sütun açmaz. AX boyutlarında sütunlar alt alta (specs/06 §4).
struct PortfolioFigures: View {
    let cost: Decimal
    let usdDifference: Decimal?
    let usdBenchmark: Decimal?
    let realized: Decimal
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) { figures }
        } else {
            HStack(alignment: .top) { figures }
        }
    }

    @ViewBuilder
    private var figures: some View {
        if cost > 0 {
            figure("Yatırdığın", amount: cost, signed: false)
        }
        if let usdDifference, let usdBenchmark {
            figure("Dolara göre", amount: usdDifference, signed: true)
                .accessibilityLabel(Text("Dolar tutsaydın \(money(usdBenchmark)) olurdu; fark \(money(usdDifference, sign: .always))"))
        }
        if realized != 0 {
            figure("Gerçekleşen", amount: realized, signed: true)
        }
    }

    private func money(_ value: Decimal, sign: SignDisplay = .automatic) -> String {
        Money(value, .TRY).formatted(locale: locale, sign: sign, fractionDigits: 0)
    }

    /// İşaretli rakam: ▲/▼ + renk; renk tek başına anlam taşımaz (REQ-X7).
    private func figure(_ title: LocalizedStringKey, amount: Decimal, signed: Bool) -> some View {
        let arrow = !signed ? "" : (amount > 0 ? "▲ " : (amount < 0 ? "▼ " : ""))
        let color: Color = !signed || amount == 0 ? .primary : (amount > 0 ? .green : .red)
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: arrow + money(signed ? abs(amount) : amount))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Grafik açıklaması: renkli düz çizgi = değer, gri kesikli = yatırdığın.
private struct ChartKey: View {
    var body: some View {
        HStack(spacing: 16) {
            key(Text("Değer"), color: .accentColor, dashed: false)
            key(Text("Yatırdığın"), color: .secondary, dashed: true)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func key(_ title: Text, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 6) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 4))
                path.addLine(to: CGPoint(x: 16, y: 4))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: dashed ? [4, 3] : []))
            .frame(width: 16, height: 8)
            title
        }
    }
}

enum ChartRange: String, CaseIterable, Identifiable {
    case month, threeMonths, year, all
    var id: Self { self }

    var label: LocalizedStringKey {
        switch self {
        case .month: "1A"
        case .threeMonths: "3A"
        case .year: "1Y"
        case .all: "Tümü"
        }
    }

    func start(from now: Date, calendar: Calendar) -> Date? {
        switch self {
        case .month: calendar.date(byAdding: .month, value: -1, to: now)
        case .threeMonths: calendar.date(byAdding: .month, value: -3, to: now)
        case .year: calendar.date(byAdding: .year, value: -1, to: now)
        case .all: nil
        }
    }
}

/// Portföy değeri grafiği: yerel fiyat kayıtları × o günkü miktar (specs/02 §6).
/// Düz çizgi; gradyan dolgu, gölge yok (specs/06 §9).
struct PortfolioChart: View {
    let trades: [Trade]
    let priceKind: PriceKind
    let range: ChartRange
    let current: Decimal
    /// Birikim'deki küçük hali: eksen, açıklama ve seçim yok.
    var isCompact = false
    @Environment(\.modelContext) private var context
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @State private var selected: Date?

    @AppStorage(SettingsKey.costMethod) private var costMethod: CostMethod = .averageCost

    /// Değer ve yatırılan tutar, aynı günler için.
    private var series: (value: [PortfolioHistory.Point], invested: [PortfolioHistory.Point]) {
        let store = PortfolioStore(context: context, calendar: calendar)
        let prices = (try? store.priceHistory(priceKind: priceKind)) ?? [:]
        let start = range.start(from: .now, calendar: calendar) ?? trades.map(\.date).min() ?? .now
        var days = Set(prices.values.flatMap { $0.map(\.date) }.filter { $0 >= calendar.startOfDay(for: start) })
        // Alım günleri de eklenir: yatırılan tutar basamağı alımın yapıldığı güne düşer.
        days.formUnion(trades.map { calendar.startOfDay(for: $0.date) }.filter { $0 >= start })
        var value = PortfolioHistory.series(trades: trades, prices: prices, days: Array(days))
        let valueDays = value.map(\.date)
        var invested = PortfolioHistory.invested(trades: trades, days: valueDays, method: costMethod)
        if current > 0 {
            value.append(.init(date: .now, value: current))
            invested += PortfolioHistory.invested(trades: trades, days: [.now], method: costMethod)
        }
        return (value, invested)
    }

    var body: some View {
        let series = series
        let points = series.value
        if points.count < 2 {
            Text("Grafik, uygulama birkaç gün fiyat kaydettikçe oluşur.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: isCompact ? 44 : 120)
        } else {
            if isCompact {
                lines(value: points, invested: series.invested)
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(height: 72)
                    .allowsHitTesting(false)
                    .accessibilityLabel(Text("Son 3 ayın değer grafiği"))
            } else {
                lines(value: points, invested: series.invested)
                    .chartXSelection(value: $selected)
                    .chartYAxis { AxisMarks(position: .trailing) }
                    .frame(height: 220)
                    .accessibilityLabel(Text("Portföy değeri ve yatırılan tutar grafiği"))
                ChartKey()
            }
        }
    }

    private func lines(value points: [PortfolioHistory.Point], invested: [PortfolioHistory.Point]) -> some View {
        Chart {
            ForEach(invested, id: \.date) { point in
                LineMark(x: .value("Tarih", point.date),
                         y: .value("Tutar", (point.value as NSDecimalNumber).doubleValue),
                         series: .value("Seri", "invested"))
                    .interpolationMethod(.stepEnd)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .foregroundStyle(Color.secondary)
            }
            ForEach(points, id: \.date) { point in
                LineMark(x: .value("Tarih", point.date),
                         y: .value("Tutar", (point.value as NSDecimalNumber).doubleValue),
                         series: .value("Seri", "value"))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Color.accentColor)
            }
            if let selected, let point = points.min(by: { abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected)) }) {
                RuleMark(x: .value("Seçili", point.date))
                    .foregroundStyle(.secondary.opacity(0.4))
                    .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                        VStack(spacing: 2) {
                            Text(verbatim: Money(point.value, .TRY).formatted(locale: locale, fractionDigits: 0))
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                            Text(point.date, format: .dateTime.day().month())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .glassEffect(.regular, in: .capsule)
                    }
            }
        }
        .chartLegend(.hidden)
        .chartYScale(domain: .automatic(includesZero: false))
    }
}
