import Charts
import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// Kart ödemeleri (REQ-L10, specs/08 §3.3): hangi karta, hangi ay, ne kadar. Kayıt oluşturmaz.
struct CardPaymentsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @State private var result: CardPlanStore.Result?
    @State private var editing: AccountEditor.Target?

    var body: some View {
        Group {
            if let result { content(result) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .navigationTitle("Kart ödemeleri")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $editing) { AccountEditor(target: $0, nextSortIndex: 0) }
        // Gövdede değil, açılışta ve her kayıttan sonra bir kez (bkz. PaymentsView.Snapshot).
        .task { load() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in load() }
    }

    private func load() { result = try? CardPlanStore(context: context).load(calendar: calendar) }

    private func content(_ result: CardPlanStore.Result) -> some View {
        let months = result.plan.months
        let accounts = Dictionary(uniqueKeysWithValues:
            ((try? context.fetch(FetchDescriptor<LedgerAccount>())) ?? []).map { ($0.id, $0) })
        return ScreenList {
            if let first = months.first {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(first.month.title(calendar: calendar)) ödemesi").font(.subheadline).foregroundStyle(.secondary)
                            HeroAmount(money: Money(first.total(), .TRY))
                        }
                        .accessibilityElement(children: .combine)
                        if months.count > 1 { MonthBars(months: months) }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                } footer: {
                    Text("Bugüne kadarki harcamaların, taksitlerin ve karttan geçen tekrarlayan ödemelerin. Yeni harcama yaptıkça artar.")
                }
            } else if result.missingStatementDay.isEmpty {
                ContentUnavailableView("Bekleyen kart ödemesi yok", systemImage: "creditcard",
                                       description: Text("Kartla harcama ya da taksit ekleyince ödemeleri burada ay ay görünür."))
            }

            ForEach(months) { month in
                Section {
                    ForEach(month.bills) { bill in
                        if let account = accounts[bill.cardID] {
                            NavigationLink { CardDetailView(account: account) } label: { CardBillRow(bill: bill) }
                        }
                    }
                } header: {
                    HStack {
                        Text(verbatim: month.month.title(calendar: calendar))
                        Spacer()
                        Text(verbatim: Money(month.total(), .TRY).formatted(locale: locale, fractionDigits: 0)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            if !result.missingStatementDay.isEmpty {
                Section {
                    ForEach(result.missingStatementDay) { card in
                        Button { editing = .existing(card) } label: {
                            LabeledContent { Text("Gir") } label: { Text(verbatim: card.name).foregroundStyle(Color.primary) }
                        }
                    }
                } header: {
                    Text("Kesim günü girilmemiş")
                } footer: {
                    Text("Ekstre kesim gününü girince bu kartların ödemeleri de görünür.")
                }
            }
        }
    }
}

/// Aylık toplamlar; yükün ne zaman hafiflediği bir bakışta. Dokunuşsuz: kaydırmayı engellemez.
private struct MonthBars: View {
    let months: [CardPaymentPlan.Month]
    @Environment(\.calendar) private var calendar

    var body: some View {
        Chart(months) { month in
            BarMark(x: .value("Ay", month.month.interval(in: calendar).start, unit: .month),
                    y: .value("Tutar", NSDecimalNumber(decimal: month.total()).doubleValue))
                .foregroundStyle(Color.accentColor)
                .cornerRadius(4)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month, count: months.count > 8 ? 3 : 1)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine()
                AxisValueLabel(format: FloatingPointFormatStyle<Double>.number.notation(.compactName))
            }
        }
        .frame(height: 130)
        .allowsHitTesting(false)
        .accessibilityHidden(true)  // aynı toplamlar ay başlıklarında
    }
}

private struct CardBillRow: View {
    let bill: CardBill
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: bill.name)
                Group {
                    status
                    if let parts { Text(verbatim: parts) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: money(bill.amount, digits: 2))
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private var status: Text {
        let due = bill.due.formatted(.dateTime.day().month(.wide))
        return switch bill.phase {
        case .closed where bill.due < calendar.startOfDay(for: .now): Text("Son ödemesi \(due) · kalan borç")
        case .closed: Text("Son ödeme \(due) · ekstre kesildi")
        case .open: Text("Son ödeme \(due) · dönem sürüyor")
        case .future: Text("Son ödeme \(due)")
        }
    }

    /// "₺2.100 harcama + ₺800 taksit"; kesilmiş ekstrede dağılım yok.
    private var parts: String? {
        guard bill.phase != .closed else { return nil }
        var result: [String] = []
        if bill.spent > 0 { result.append(String(localized: "\(money(bill.spent)) harcama")) }
        if bill.installments > 0 { result.append(String(localized: "\(money(bill.installments)) taksit")) }
        if bill.recurring > 0 { result.append(String(localized: "\(money(bill.recurring)) tekrarlayan")) }
        return result.joined(separator: " + ")
    }

    private func money(_ value: Decimal, digits: Int = 0) -> String {
        Money(value, bill.currency).formatted(locale: locale, fractionDigits: digits)
    }
}

/// Ödemeler'deki giriş satırı: en yakın ayın kart toplamı.
struct CardPaymentsLinkLabel: View {
    let plan: CardPaymentPlan
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    var body: some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Kart ödemeleri")
                    Group {
                        if let first = plan.months.first {
                            Text("\(first.month.title(calendar: calendar)) · \(Set(first.bills.map(\.cardID)).count) kart")
                        } else {
                            Text("Hangi ay, hangi karta, ne kadar")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "creditcard")
            }
            Spacer()
            if let first = plan.months.first {
                Text(verbatim: Money(first.total(), .TRY).formatted(locale: locale, fractionDigits: 0)).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
