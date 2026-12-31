import Combine
import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// Ödemeler sekmesi (REQ-I5, specs/10 §5, specs/06 §10). Yaklaşan her ödemenin ve kaynağının tek yeri:
/// 7 günlük toplam, onay bekleyenler, yaklaşan ödemeler; ardından kartlar, krediler, alacak/borç, abonelikler, kira.
/// Kayıt oluşturmaz.
struct PaymentsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @State private var month = LedgerMonth(containing: .now, calendar: .current)
    @State private var selectedDay: Date?
    @State private var snapshot: Snapshot?
    @State private var editing: LedgerTransaction?
    @State private var showsCalendar = false
    @State private var showsAll = false
    @Environment(\.scenePhase) private var scenePhase

    /// Ekranın bütün hesabı. Gövdede değil, açılışta ve her kayıttan sonra bir kez yapılır: gövdede
    /// hesaplanırken (bölümler hiç çizilmese bile) Ödemeler açılınca uygulama boşa çıkmıyordu
    /// (PaymentsUITests; tanı: hiçbir bölüm çizilmeden de kilitleniyordu, Özet'ten başka sayfa açılıyordu).
    struct Snapshot {
        var items: [UpcomingPayment]
        var balance: Decimal?
        var pending: [LedgerTransaction]
        var cards: [(LedgerAccount, CardStatement)]
        /// Kart hesabı yoksa `nil`.
        var cardPlan: CardPaymentPlan?
    }

    private func compute() -> Snapshot {
        let today = calendar.startOfDay(for: .now)
        let store = InsightStore(context: context)
        let accounts = ((try? context.fetch(FetchDescriptor<LedgerAccount>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? [])
            .filter { !$0.isArchived }
        let installments = InstallmentStore(context: context)
        return Snapshot(
            items: (try? store.upcomingPayments(from: today, days: 92, calendar: calendar)) ?? [],
            balance: try? store.liquidBalance(),
            pending: ((try? RecurringStore(context: context).pendingDrafts()) ?? []).filter { $0.recurrenceID != nil },
            cards: accounts.compactMap { account in
                (try? installments.statement(for: account, calendar: calendar)).map { (account, $0) }
            },
            cardPlan: accounts.contains { $0.kind == .card } ? (try? CardPlanStore(context: context).load(calendar: calendar))?.plan : nil)
    }

    var body: some View {
        Group {
            if let snapshot {
                content(snapshot)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Ödemeler")
        .sheet(item: $editing) { TransactionEditor(mode: .edit($0)) }
        .task { if snapshot == nil { snapshot = compute() } }
        // Sekme açık kaldığından gün değişmiş olabilir.
        .onChange(of: scenePhase) { _, phase in if phase == .active { snapshot = compute() } }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            snapshot = compute()
        }
    }

    private func content(_ snapshot: Snapshot) -> some View {
        let today = calendar.startOfDay(for: .now)
        let items = snapshot.items
        let week = PaymentCalendar.window(items, from: today, days: 7, calendar: calendar)
        let thirty = PaymentCalendar.window(items, from: today, days: 30, calendar: calendar)
        let income = PaymentCalendar.nextIncome(items, from: today, calendar: calendar)
        let listed = selectedDay.map { day in items.filter { $0.date == day } } ?? thirty.items
        let collapsedCount = 5
        let visible = showsAll || selectedDay != nil || listed.count <= collapsedCount + 1 ? listed : Array(listed.prefix(collapsedCount))

        return ScreenList {
            Section {
                CalendarHeader(week: week, income: income)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
            } footer: {
                if let balance = snapshot.balance {
                    let after = PaymentCalendar.balance(starting: balance, items: thirty.items)
                    if after.lowest < 0, let date = after.lowestDate {
                        Text("Nakit ve banka hesapların \(date.formatted(.dateTime.day().month(.wide))) günü \(money(-after.lowest)) eksiye düşebilir.")
                            .foregroundStyle(.orange)
                    } else {
                        Text("30 gün içindeki gelir ve ödemelerden sonra nakit ve banka hesaplarında \(money(after.end)) kalır.")
                    }
                }
            }

            // Senden iş bekleyen tek bölüm; bu yüzden kaynakların ve takvimin önünde.
            if !snapshot.pending.isEmpty {
                PendingDraftsSection(drafts: snapshot.pending) { editing = $0 }
            }

            // Kart toplamı ve sonraki aylar; kart kart şimdiki ekstre aşağıda.
            if let plan = snapshot.cardPlan {
                Section {
                    NavigationLink { CardPaymentsView() } label: { CardPaymentsLinkLabel(plan: plan) }
                        .accessibilityIdentifier("payments.cards")
                }
            }

            // Takvim isteyene: kapalıyken tek satır. Seçilen günün listesi hemen altında.
            Section {
                Button {
                    showsCalendar.toggle()
                    if !showsCalendar { selectedDay = nil }
                } label: {
                    HStack {
                        Label("Takvim", systemImage: "calendar")
                        Spacer()
                        Image(systemName: showsCalendar ? "chevron.up" : "chevron.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsCalendar ? Text("Açık") : Text("Kapalı"))
                if showsCalendar {
                    MonthGrid(month: $month, items: items, selectedDay: $selectedDay)
                }
            } footer: {
                if showsCalendar {
                    Text("Yeşil nokta gelir, diğerleri ödeme. Güne dokununca listesi aşağıda.")
                }
            }

            Section {
                if listed.isEmpty {
                    Text(selectedDay == nil ? LocalizedStringKey("Önümüzdeki 30 günde bilinen ödeme yok.") : LocalizedStringKey("Bu gün için ödeme yok."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(visible) { item in
                        UpcomingRow(item: item)
                    }
                    if visible.count < listed.count {
                        Button("Tümünü göster (\(listed.count))") { showsAll = true }
                    }
                }
            } header: {
                if let selectedDay {
                    Text(selectedDay.formatted(.dateTime.day().month(.wide).weekday(.wide)))
                } else {
                    Text("Önümüzdeki 30 gün")
                }
            } footer: {
                Text("Kartla ödenen abonelikler kart ödemesinin içindedir. \"Tahmini\" tutarlar geçmiş ödemelerden.")
            }

            if !snapshot.cards.isEmpty {
                Section("Kartlar") {
                    ForEach(snapshot.cards, id: \.0.id) { card in
                        NavigationLink { CardDetailView(account: card.0) } label: {
                            CardSummaryRow(account: card.0, statement: card.1)
                        }
                    }
                }
            }

            // Ödemelerin kaynakları.
            Section("Takip ettiklerin") {
                NavigationLink { LoansView() } label: { LoansLinkLabel() }
                NavigationLink { PeopleView() } label: { DebtsLinkLabel() }
                NavigationLink { SubscriptionsView() } label: { SubscriptionsLinkLabel() }
                NavigationLink { RentContractsView() } label: { RentLinkLabel() }
            }
        }
    }

    private func money(_ value: Decimal) -> String { Money(value, .TRY).formatted(locale: locale, fractionDigits: 0) }
}

/// "Önümüzdeki 7 günde ₺21.400 ödeme var · maaşa 5 gün".
private struct CalendarHeader: View {
    let week: PaymentCalendar.Window
    let income: (payment: UpcomingPayment, days: Int)?
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Önümüzdeki 7 gün").font(.subheadline).foregroundStyle(.secondary)
            HeroAmount(money: Money(week.outgoing, .TRY))
            HStack(spacing: 6) {
                Text("\(week.items.filter { !$0.isIncome }.count) ödeme")
                if let income {
                    Text(verbatim: "·")
                    if income.days == 0 {
                        Text("\(income.payment.title) bugün")
                    } else {
                        Text("\(income.payment.title): \(income.days) gün sonra")
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Ay ızgarası: ödemeli günlerde nokta, gelirli günlerde yeşil nokta; dokununca o günün kalemleri.
private struct MonthGrid: View {
    @Binding var month: LedgerMonth
    let items: [UpcomingPayment]
    @Binding var selectedDay: Date?
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale

    var body: some View {
        let days = self.days
        let byDay = Dictionary(grouping: items, by: \.date)
        let today = calendar.startOfDay(for: .now)
        let large = largeDays(byDay)
        VStack(spacing: 10) {
            HStack {
                Button("Önceki ay", systemImage: "chevron.left") { move(-1) }
                    .labelStyle(.iconOnly)
                    .disabled(month <= LedgerMonth(containing: .now, calendar: calendar))
                Spacer()
                Text(verbatim: month.title(calendar: calendar)).font(.headline)
                Spacer()
                Button("Sonraki ay", systemImage: "chevron.right") { move(1) }
                    .labelStyle(.iconOnly)
                    .disabled(month >= LedgerMonth(containing: .now, calendar: calendar).next.next)
            }
            .buttonStyle(.borderless)
            // Tembel olmayan Grid: List satırı içindeki LazyVGrid, bu ekrandan bir sayfaya geçilirken
            // yerleşim döngüsüne girip uygulamayı kilitliyordu (kart ayrıntısı açılmıyordu). 42 hücre
            // için tembel yükleme gereksiz.
            Grid(horizontalSpacing: 4, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                        Text(verbatim: symbol).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(Array(weeks(days).enumerated()), id: \.offset) { _, week in
                    GridRow {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            if let day {
                                let dayItems = byDay[day] ?? []
                                DayCell(day: day, items: dayItems, isToday: day == today, isPast: day < today,
                                        isSelected: selectedDay == day, isLarge: large.contains(day))
                                    .onTapGesture { selectedDay = selectedDay == day ? nil : day }
                            } else {
                                Color.clear.frame(maxWidth: .infinity, minHeight: 46)
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Günleri 7'li haftalara böler; son hafta boşlukla tamamlanır.
    private func weeks(_ days: [Date?]) -> [[Date?]] {
        let padded = days + Array(repeating: nil, count: (7 - days.count % 7) % 7)
        return stride(from: 0, to: padded.count, by: 7).map { Array(padded[$0..<$0 + 7]) }
    }

    /// Görünen ayın en büyük (en çok 3) ödeme günü; ₺1.000 altı sayılmaz.
    private func largeDays(_ byDay: [Date: [UpcomingPayment]]) -> Set<Date> {
        let interval = month.interval(in: calendar)
        var totals: [(day: Date, total: Decimal)] = []
        for (day, dayItems) in byDay where day >= interval.start && day < interval.end {
            var total: Decimal = 0
            for item in dayItems where !item.isIncome { total += item.amount }
            if total >= 1_000 { totals.append((day, total)) }
        }
        totals.sort { $0.total != $1.total ? $0.total > $1.total : $0.day < $1.day }
        return Set(totals.prefix(3).map(\.day))
    }

    private func move(_ step: Int) {
        month = step > 0 ? month.next : month.previous
        selectedDay = nil
    }

    /// Haftanın ilk günü takvime göre (tr: Pazartesi).
    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// Ayın günleri, başında haftanın ilk gününe kadar boşluk.
    private var days: [Date?] {
        let interval = month.interval(in: calendar)
        let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 30
        let weekday = calendar.component(.weekday, from: interval.start)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let dates = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        return Array(repeating: nil, count: leading) + dates.map { Optional($0) }
    }
}

private struct DayCell: View {
    let day: Date
    let items: [UpcomingPayment]
    let isToday: Bool
    let isPast: Bool
    let isSelected: Bool
    var isLarge = false
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale

    var body: some View {
        let outgoing = items.filter { !$0.isIncome }
        let incoming = items.contains(where: \.isIncome)
        var total: Decimal = 0
        for item in outgoing { total += item.amount }
        let summary: Text = items.isEmpty
            ? Text("Ödeme yok")
            : Text("\(items.count) kalem, \(Money(total, .TRY).formatted(locale: locale, fractionDigits: 0))")
        return VStack(spacing: 2) {
            Text(verbatim: "\(calendar.component(.day, from: day))")
                .font(.callout.weight(isToday || isLarge ? .bold : .regular))
                .foregroundStyle(isPast ? .tertiary : .primary)
                .monospacedDigit()
            HStack(spacing: 2) {
                ForEach(0..<min(outgoing.count, 3), id: \.self) { _ in
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                }
                if incoming { Circle().fill(Color.green).frame(width: 5, height: 5) }
            }
            .frame(height: 5)
            if isLarge {
                Text(verbatim: compact(total))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 46)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.18))
            } else if isToday {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor.opacity(0.5))
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day.formatted(.dateTime.day().month(.wide))))
        .accessibilityValue(summary)
        .accessibilityAddTraits(.isButton)
    }

    /// "₺22,5 B" — hücreye sığan kısa tutar.
    private func compact(_ value: Decimal) -> String {
        "₺" + value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
    }
}

struct UpcomingRow: View {
    let item: UpcomingPayment
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title)
                HStack(spacing: 4) {
                    Text(item.date.formatted(.dateTime.day().month(.wide).weekday(.abbreviated)))
                    if item.isEstimate { Text("· tahmini") }
                    if item.isPartial { Text("· ekstre şu ana kadar") }
                    if case .card = item.source, !item.isPartial { Text("· son ödeme") }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text(verbatim: Money(item.amount, .TRY).formatted(locale: locale, sign: item.isIncome ? .always : .automatic))
                .monospacedDigit()
                .foregroundStyle(item.isIncome ? Color.green : Color.primary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Özet'teki tek satır: 7 günün toplamı ve sıradaki ödeme; dokununca Ödemeler sekmesi.
struct UpcomingPaymentsRow: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    // Gözlem için: işlem, kural ya da kredi değişince yeniden hesaplanır.
    @Query private var transactions: [LedgerTransaction]
    @Query private var rules: [RecurringRule]
    @Query private var loans: [Loan]

    var body: some View {
        let today = calendar.startOfDay(for: .now)
        let items = (try? InsightStore(context: context).upcomingPayments(from: today, days: 7, calendar: calendar)) ?? []
        let week = PaymentCalendar.window(items, from: today, days: 7, calendar: calendar)
        let next = week.items.first { !$0.isIncome }
        Button { router.show(.payments) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Önümüzdeki 7 gün")
                    Group {
                        if let next {
                            Text("Sırada \(next.title), \(next.date.formatted(.dateTime.day().month(.wide)))")
                        } else {
                            Text("Bilinen ödeme yok")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if next != nil {
                    Text(verbatim: Money(week.outgoing, .TRY).formatted(locale: locale, fractionDigits: 0))
                        .monospacedDigit()
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("summary.upcoming")
        .accessibilityHint(Text("Ödemeler'i aç"))
    }
}
