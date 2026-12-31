import Charts
import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// Aylık özet (REQ-B3, B4; T1.6). Rakam kahramandır; kart yok, sistem listesi (specs/06 §2, §10).
/// Ekran tek soruya cevap verir: bu ay neredeyim. Kategorinin harcaması ve limiti aynı satırdadır;
/// yaklaşan ödemeler tek satır, ayrıntısı Ödemeler sekmesinde (specs/06 §10).
struct SummaryView: View {
    @Query(sort: \LedgerTransaction.date, order: .reverse) private var transactions: [LedgerTransaction]
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(PriceBoard.self) private var board
    @Environment(StoreHost.self) private var host
    @AppStorage(SettingsKey.syncProblemSeen) private var syncProblemSeen = ""
    // Gözlem için: bütçe değişince ekran yeniden hesaplanır.
    @Query private var budgets: [Budget]
    @State private var budgetDetail: BudgetRoute?
    @AppStorage(SettingsKey.reportSeen) private var reportSeen = ""

    /// Özet ana para biriminde; diğer para birimleri ayrıca belirtilir (kur desteği M2).
    private let currency = CurrencyCode.TRY

    private var selectedMonth: LedgerMonth? { router.selectedMonth }
    private var month: LedgerMonth { selectedMonth ?? LedgerMonth(containing: .now, calendar: calendar) }

    /// Dağılım üst kategoriler üzerinden: alt kategori harcaması üstüne toplanır.
    private var entries: [LedgerEntry] {
        transactions.map { transaction in
            var entry = transaction.entry
            entry.categoryID = transaction.category?.parent?.id ?? transaction.category?.id
            return entry
        }
    }

    private var categoriesByID: [UUID: LedgerCategory] {
        var result: [UUID: LedgerCategory] = [:]
        for transaction in transactions {
            guard let category = transaction.category else { continue }
            let top = category.parent ?? category
            result[top.id] = top
        }
        return result
    }

    var body: some View {
        Group {
            if transactions.isEmpty {
                ContentUnavailableView {
                    Label("Henüz işlem yok", systemImage: "house")
                } description: {
                    Text("İlk gelir ya da giderini ekle; aylık özet burada görünecek.")
                } actions: {
                    AddTransactionButton()
                }
            } else {
                summaryList
            }
        }
        .navigationTitle("Özet")
        .navigationDestination(item: router.binding(\.reportMonth)) { month in
            MonthlyReportView(month: month)
        }
        // Satır, "Günde" rakamı, widget ve bildirim aynı yoldan açar; ikinci bir NavigationLink eklenmez
        // (AppRouter.binding'deki gezinti döngüsü).
        .navigationDestination(isPresented: router.binding(\.isPresentingBudget)) {
            BudgetView()
        }
        .navigationDestination(item: $budgetDetail) { route in
            BudgetDetailView(budgetID: route.id, month: month)
        }
    }

    /// Ayın ilk 7 günü, kapanan ayın raporu Özet'in başında durur (specs/10 §1, K1).
    private var pendingReport: (LedgerMonth, MonthlyReport)? {
        guard selectedMonth == nil, calendar.component(.day, from: .now) <= 7 else { return nil }
        let closed = LedgerMonth(containing: .now, calendar: calendar).previous
        guard reportSeen != closed.key,
              let report = try? InsightStore(context: context).report(for: closed, now: .now, calendar: calendar),
              report.hasContent else { return nil }
        return (closed, report)
    }

    private var summaryList: some View {
        let entries = entries
        let summary = MonthlySummary(entries: entries, month: month, currency: currency, calendar: calendar)
        let previous = MonthlySummary(entries: entries, month: month.previous, currency: currency, calendar: calendar)
        // Genel bütçe varsa günlük hak bütçenin kalanından, yoksa ayın netinden (REQ-B4).
        let statuses = budgets.isEmpty ? [] : ((try? BudgetStore(context: context)
            .statuses(for: month, calendar: calendar, rate: board.rateToTRY)) ?? [])
        let overall = statuses.first { $0.categoryID == nil }
        let allowance = DailyAllowance(remaining: overall?.remaining ?? summary.net, month: month, today: .now, calendar: calendar)
        let categories = categoriesByID

        return ScreenList {
            if let problem = host.syncProblem, syncProblemSeen != problem.rawValue {
                Section {
                    SyncProblemRow(problem: problem) { withAnimation { syncProblemSeen = problem.rawValue } }
                }
            }

            if let pending = pendingReport {
                let closed = pending.0
                Section {
                    ReportBanner(month: closed, report: pending.1,
                                 open: { router.reportMonth = closed },
                                 close: { withAnimation { reportSeen = closed.key } })
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 16) {
                    MonthMenu(month: month, selection: router.binding(\.selectedMonth))
                    MonthHeader(summary: summary, change: summary.expenseChange(from: previous),
                                allowance: allowance, hasBudget: overall != nil) { router.isPresentingBudget = true }
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 12, trailing: 4))
            } footer: {
                if !summary.otherCurrencies.isEmpty {
                    let codes = summary.otherCurrencies.map(\.rawValue).sorted().joined(separator: ", ")
                    Text("\(codes) cinsinden kayıtlar bu toplama dahil değil.")
                }
            }

            // Yalnız içinde bulunulan ay: geçmiş bir aya bakarken "bu hafta" anlamsız.
            if month == LedgerMonth(containing: .now, calendar: calendar) {
                Section { UpcomingPaymentsRow() }
            }

            Section {
                if !summary.expenseByCategory.isEmpty {
                    CategoryBreakdown(items: summary.expenseByCategory, categories: categories, currency: currency,
                                      statuses: statuses) { budgetDetail = BudgetRoute(id: $0) }
                }
                Button { router.isPresentingBudget = true } label: { BudgetLinkRow(statuses: statuses) }
                    .buttonStyle(.plain)
            } header: {
                Text("Harcama ve bütçe")
            }

            Section {
                // Yalnız gerçekleşmiş kayıtlar: planlanmış gelecek taksitler ve onay bekleyen taslaklar burada değil.
                ForEach(Array(transactions.filter { $0.status == .posted }.prefix(3))) { transaction in
                    TransactionRow(transaction: transaction)
                }
                Button("Tüm işlemler") { router.show(.ledger) }
            } header: {
                Text("Son işlemler")
            }

            Section {
                NavigationLink { ReportsListView() } label: {
                    Label("Aylık raporlar", systemImage: "doc.text.magnifyingglass")
                }
            }
        }
    }
}

/// Özet'ten açılan bütçe ayrıntısı.
private struct BudgetRoute: Identifiable, Hashable {
    let id: UUID
}

/// "Bütçe" bağlantısı. Alt kategori limitleri ve bu ay harcama olmayan bütçeler dağılımda satır
/// açmadığından, aşılan limit sayısı burada hep görünür.
private struct BudgetLinkRow: View {
    let statuses: [BudgetStatus]
    @Environment(\.locale) private var locale

    var body: some View {
        let over = statuses.filter { $0.level == .over }.count
        HStack {
            Label("Bütçe", systemImage: "gauge.with.needle")
            Spacer()
            Group {
                if statuses.isEmpty {
                    Text("limit belirle").foregroundStyle(.secondary)
                } else if over > 0 {
                    Text("\(over) limit aşıldı").foregroundStyle(.red)
                } else if let overall = statuses.first(where: { $0.categoryID == nil }) {
                    Text("\(overall.remaining.formatted(locale: locale, fractionDigits: 0)) kaldı").foregroundStyle(.secondary)
                } else {
                    Text("limitler aşılmadı").foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Ayın özeti: kalan tutar kahraman; altında gelirin ne kadarının harcandığını gösteren tek çubuk ve
/// etiketli sütunlar (gelir / gider / içinde bulunulan ayda günlük hak). Satır içi "·" dizileri yerine her rakamın kendi etiketi var.
private struct MonthHeader: View {
    let summary: MonthlySummary
    let change: Decimal?
    /// Yalnız içinde bulunulan ayda var.
    let allowance: DailyAllowance?
    let hasBudget: Bool
    let openBudget: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isCurrentMonth: Bool { allowance != nil }

    private var spentShare: Double? {
        guard summary.income.amount > 0 else { return nil }
        return (summary.expense.amount / summary.income.amount as NSDecimalNumber).doubleValue
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if summary.net.isNegative {
                        Text("Gelirinden fazla harcadın")
                    } else {
                        Text(isCurrentMonth ? "Bu ay kalan" : "Ay sonunda kalan")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                HeroAmount(money: summary.net)
            }
            if let spentShare {
                SpendBar(share: spentShare)
                    .accessibilityLabel(Text("Gelirin \(Decimal(spentShare).formattedPercent(locale: locale, fractionDigits: 0)) kadarı harcandı"))
            }
            // AX yazı boyutlarında sütunlar alt alta; rakam kesilmez (specs/06 §4).
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) { figures }
            } else {
                HStack(alignment: .top) { figures }
            }
        }
    }

    @ViewBuilder
    private var figures: some View {
        figure(title: "Gelir", value: summary.income, note: nil)
        figure(title: "Gider", value: summary.expense, note: changeNote)
        if let allowance {
            // Günlük hak ayrı bir kahraman değil, ayın üçüncü rakamı; dokununca Bütçe.
            Button(action: openBudget) {
                figure(title: "Günde", value: allowance.perDay, note: Text("\(allowance.remainingDays) gün kaldı"))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Bugün harcayabileceğin \(allowance.perDay.formatted(locale: locale, fractionDigits: 0)), \(allowance.remainingDays) gün kaldı"))
            .accessibilityHint(hasBudget ? Text("Bütçene göre. Bütçeyi aç") : Text("Kalan tutara göre. Bütçeyi aç"))
        }
    }

    private var changeNote: Text? {
        guard let change, change != 0 else { return nil }
        let percent = (change < 0 ? -change : change).formattedPercent(locale: locale, fractionDigits: 0)
        return change > 0 ? Text("geçen aydan \(percent) fazla") : Text("geçen aydan \(percent) az")
    }

    private func figure(title: LocalizedStringKey, value: Money, note: Text?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(verbatim: value.formatted(locale: locale, fractionDigits: 0))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .fixedSize()
            if let note { note.font(.footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Gelirin harcanan payı. Gelir aşılırsa çubuk dolu ve kırmızı (renk anlam taşır).
private struct SpendBar: View {
    let share: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(share > 1 ? Color.red : Color.accentColor)
                    .frame(width: proxy.size.width * min(max(share, 0), 1))
            }
        }
        .frame(height: 8)
    }
}

/// Ay seçici. Seçim sekmeler arasında ortak olduğundan (AppRouter.selectedMonth) geçmiş bir aydayken
/// yanında "Bu aya dön" durur; içinde bulunulan ay seçilince seçim temizlenir.
struct MonthMenu: View {
    let month: LedgerMonth
    @Binding var selection: LedgerMonth?
    @Environment(\.calendar) private var calendar

    private var current: LedgerMonth { LedgerMonth(containing: .now, calendar: calendar) }

    private var recentMonths: [LedgerMonth] {
        Array(sequence(first: current) { $0.previous }.prefix(12))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            menu
            if month != current {
                Spacer()
                Button("Bu aya dön") { selection = nil }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
        }
    }

    private var menu: some View {
        Menu {
            Picker("Ay", selection: Binding(get: { month }, set: { selection = $0 == current ? nil : $0 })) {
                ForEach(recentMonths, id: \.self) { item in
                    Text(title(item)).tag(item)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title(month))
                #if os(iOS)
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                #endif
            }
            .font(.headline)
        }
        .tint(.primary)
        #if os(macOS)
        .menuStyle(.button)
        .buttonStyle(.glass)
        .controlSize(.large)
        .fixedSize()
        #endif
    }

    private func title(_ month: LedgerMonth) -> String {
        month.interval(in: calendar).start.formatted(.dateTime.month(.wide).year())
    }
}

/// Harcama dağılımı: tek yığın çubuk (kategori renkleri yalnız burada ve rozette, specs/06 §3) ve en büyük
/// kalemler. Beşten fazla kategori varsa ilk dördü, limiti olanlar ve "Diğer" satırı. Satırda çubuk yalnız
/// limiti olan kategoride: limitin ne kadarının harcandığı; dokununca bütçe ayrıntısı.
private struct CategoryBreakdown: View {
    let items: [MonthlySummary.CategoryTotal]
    let categories: [UUID: LedgerCategory]
    let currency: CurrencyCode
    let statuses: [BudgetStatus]
    let open: (UUID) -> Void

    private struct Segment: Identifiable {
        let id: String
        let share: Double
        let color: Color
    }

    private func budgetStatus(_ item: MonthlySummary.CategoryTotal) -> BudgetStatus? {
        guard let id = item.categoryID else { return nil }
        return statuses.first { $0.categoryID == id }
    }

    private var split: (shown: [MonthlySummary.CategoryTotal], rest: [MonthlySummary.CategoryTotal]) {
        guard items.count > 5 else { return (items, []) }
        var shown: [MonthlySummary.CategoryTotal] = []
        var rest: [MonthlySummary.CategoryTotal] = []
        for (index, item) in items.enumerated() {
            if index < 4 || budgetStatus(item) != nil { shown.append(item) } else { rest.append(item) }
        }
        return (shown, rest)
    }
    private var shown: [MonthlySummary.CategoryTotal] { split.shown }
    private var rest: [MonthlySummary.CategoryTotal] { split.rest }

    private func color(_ item: MonthlySummary.CategoryTotal) -> Color {
        item.categoryID.flatMap { categories[$0] }?.color.color ?? .secondary
    }

    private var segments: [Segment] {
        var result = shown.map { item in
            Segment(id: item.categoryID?.uuidString ?? "none", share: (item.share as NSDecimalNumber).doubleValue, color: color(item))
        }
        if !rest.isEmpty {
            let share = rest.reduce(Decimal(0)) { $0 + $1.share }
            result.append(Segment(id: "rest", share: (share as NSDecimalNumber).doubleValue, color: .gray))
        }
        return result
    }

    var body: some View {
        Chart(segments) { segment in
            BarMark(x: .value("Pay", segment.share))
                .foregroundStyle(segment.color)
        }
        .chartXScale(domain: 0...max(segments.reduce(0) { $0 + $1.share }, 0.0001))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .frame(height: 10)
        .clipShape(Capsule())
        .padding(.vertical, 4)
        .accessibilityHidden(true)

        ForEach(shown, id: \.categoryID) { item in
            let category = item.categoryID.flatMap { categories[$0] }
            let row = ShareRow(total: item.total, share: item.share) {
                CategoryBadge(systemImage: category?.resolvedSymbol ?? "circle.dashed", color: color(item))
            } title: {
                if let category { Text(verbatim: category.name) } else { Text("Kategorisiz") }
            }
            if let status = budgetStatus(item) {
                Button { open(status.id) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        row
                        PaceBar(status: status, height: 6)
                        LimitText(status: status)
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Bütçe ayrıntısını aç"))
            } else {
                row
            }
        }
        if !rest.isEmpty {
            let total = rest.reduce(Decimal(0)) { $0 + $1.total.amount }
            let share = rest.reduce(Decimal(0)) { $0 + $1.share }
            ShareRow(total: Money(total, currency), share: share) {
                CategoryBadge(systemImage: "ellipsis.circle", color: .gray)
            } title: {
                Text("Diğer \(rest.count) kategori")
            }
        }
    }
}

/// "₺477 kaldı · limit ₺4.500" ya da "₺250 aşıldı · limit ₺4.000".
private struct LimitText: View {
    let status: BudgetStatus
    @Environment(\.locale) private var locale

    private func money(_ value: Money) -> String { value.formatted(locale: locale, fractionDigits: 0) }

    var body: some View {
        Group {
            if status.level == .over {
                Text("\(money(status.spent - status.limit)) aşıldı · limit \(money(status.limit))").foregroundStyle(.red)
            } else {
                Text("\(money(status.remaining)) kaldı · limit \(money(status.limit))").foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .monospacedDigit()
    }
}

private struct ShareRow<Badge: View, Title: View>: View {
    let total: Money
    let share: Decimal
    @ViewBuilder let badge: Badge
    @ViewBuilder let title: Title
    @Environment(\.locale) private var locale

    var body: some View {
        HStack {
            badge
            title
            Spacer()
            Text(verbatim: total.formatted(locale: locale))
                .monospacedDigit()
            Text(verbatim: share.formattedPercent(locale: locale, fractionDigits: 0))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
