import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// iOS arama sekmesi (specs/06 §6.1, §10; T1.4).
///
/// Metin araması + token'lar: kategori, hesap, dönem. Arama boşken son aramalar ve sık kategoriler;
/// sonuçların başında "N işlem · net ₺X" özeti (ör. "Çınar Market'e bu ay ne kadar?").
struct SearchView: View {
    @Query(sort: \LedgerTransaction.date, order: .reverse) private var transactions: [LedgerTransaction]
    @Query(sort: \LedgerCategory.sortIndex) private var categories: [LedgerCategory]
    @Query(filter: #Predicate<LedgerAccount> { !$0.isArchived }, sort: \LedgerAccount.sortIndex)
    private var accounts: [LedgerAccount]
    @Environment(\.calendar) private var calendar
    @Environment(\.locale) private var locale
    @State private var filter = TransactionFilter()
    @State private var tokens: [SearchToken] = []
    @AppStorage(SettingsKey.recentSearches) private var recentText = ""

    private var isIdle: Bool { filter.query.isEmpty && tokens.isEmpty }

    private var results: [LedgerTransaction] {
        guard !isIdle else { return [] }
        let now = Date.now
        return transactions.filter { transaction in
            transaction.status == .posted && filter.matches(transaction)
                && tokens.allSatisfy { $0.matches(transaction, now: now, calendar: calendar) }
        }
    }

    var body: some View {
        content
            .navigationTitle("Ara")
            .searchable(text: $filter.query, tokens: $tokens, prompt: Text("Satıcı, not, kategori")) { token in
                Label { Text(verbatim: token.title(calendar: calendar)) } icon: { Image(systemName: token.systemImage) }
            }
            .searchSuggestions { suggestions }
            .onSubmit(of: .search) { remember(filter.query) }
    }

    @ViewBuilder
    private var content: some View {
        if isIdle {
            idleList
        } else {
            let results = results
            TransactionList(transactions: results, summary: results.isEmpty ? nil : summary(results))
                .overlay {
                    if results.isEmpty {
                        if filter.query.isEmpty {
                            ContentUnavailableView("Bu seçime uyan işlem yok", systemImage: "line.3.horizontal.decrease.circle")
                        } else {
                            ContentUnavailableView.search(text: filter.query)
                        }
                    }
                }
        }
    }

    // MARK: Boş durum

    private var recent: [String] { recentText.split(separator: "\n").map(String.init) }

    /// Son 3 ayda en çok kullanılan üst kategoriler.
    private var frequentCategories: [LedgerCategory] {
        let since = calendar.date(byAdding: .month, value: -3, to: .now) ?? .distantPast
        var counts: [UUID: (LedgerCategory, Int)] = [:]
        for transaction in transactions where transaction.date >= since && transaction.status == .posted {
            guard let category = transaction.category else { continue }
            let top = category.parent ?? category
            counts[top.id] = (top, (counts[top.id]?.1 ?? 0) + 1)
        }
        return counts.values.sorted { $0.1 > $1.1 }.prefix(6).map { $0.0 }
    }

    @ViewBuilder
    private var idleList: some View {
        let recent = recent
        let frequent = frequentCategories
        if recent.isEmpty && frequent.isEmpty {
            ContentUnavailableView("İşlemlerinde ara", systemImage: "magnifyingglass",
                                   description: Text("Satıcı, not veya kategori adı yaz."))
        } else {
            List {
                if !recent.isEmpty {
                    Section {
                        ForEach(recent, id: \.self) { query in
                            Button { filter.query = query } label: {
                                Label { Text(verbatim: query) } icon: { Image(systemName: "clock.arrow.circlepath") }
                            }
                            .tint(.primary)
                        }
                        Button("Son aramaları temizle", role: .destructive) { recentText = "" }
                    } header: {
                        Text("Son aramalar")
                    }
                }
                if !frequent.isEmpty {
                    Section {
                        ForEach(frequent) { category in
                            Button { tokens = [.category(category.id, category.name, category.resolvedSymbol)] } label: {
                                HStack {
                                    CategoryBadge(systemImage: category.resolvedSymbol, color: category.color.color)
                                    Text(verbatim: category.name)
                                }
                            }
                            .tint(.primary)
                        }
                    } header: {
                        Text("Kategoriye göre")
                    } footer: {
                        Text("Aramaya kategori, hesap ya da dönem eklemek için yazmaya başla; öneriler alanın altında çıkar.")
                    }
                }
            }
        }
    }

    // MARK: Öneriler

    @ViewBuilder
    private var suggestions: some View {
        let needle = MerchantKey.normalize(filter.query)
        let used = Set(tokens.map(\.kindKey))
        if !used.contains("period") {
            ForEach(SearchToken.Period.allCases, id: \.self) { period in
                let token = SearchToken.period(period)
                if needle.isEmpty || MerchantKey.normalize(token.title(calendar: calendar)).contains(needle) {
                    Label { Text(verbatim: token.title(calendar: calendar)) } icon: { Image(systemName: token.systemImage) }
                        .searchCompletion(token)
                }
            }
        }
        if !needle.isEmpty {
            if !used.contains("category") {
                ForEach(categories.filter { !$0.isArchived && MerchantKey.normalize($0.name).contains(needle) }.prefix(4)) { category in
                    Label { Text(verbatim: category.path) } icon: { Image(systemName: category.resolvedSymbol) }
                        .searchCompletion(SearchToken.category(category.id, category.name, category.resolvedSymbol))
                }
            }
            if !used.contains("account") {
                ForEach(accounts.filter { MerchantKey.normalize($0.name).contains(needle) }.prefix(3)) { account in
                    Label { Text(verbatim: account.name) } icon: { Image(systemName: account.kind.systemImage) }
                        .searchCompletion(SearchToken.account(account.id, account.name, account.kind.systemImage))
                }
            }
        }
    }

    // MARK: Yardımcılar

    /// "12 işlem · net −₺3.480" — yalnız TRY kayıtlar toplanır; diğerleri ayrıca belirtilir.
    private func summary(_ results: [LedgerTransaction]) -> Text {
        let tryResults = results.filter { $0.amount.currency == .TRY }
        let net = tryResults.map(\.signedAmount).sum(in: .TRY)
        let others = results.count - tryResults.count
        let total = net.formatted(locale: locale, sign: .always, fractionDigits: 0)
        return others > 0
            ? Text("\(results.count) işlem · net \(total) (\(others) dövizli kayıt hariç)")
            : Text("\(results.count) işlem · net \(total)")
    }

    private func remember(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let list = [trimmed] + recent.filter { MerchantKey.normalize($0) != MerchantKey.normalize(trimmed) }
        recentText = list.prefix(5).joined(separator: "\n")
    }
}

/// Arama token'ı: kategori (üst kategori seçilirse alt kategoriler de), hesap, dönem.
enum SearchToken: Identifiable, Hashable {
    case category(UUID, String, String)
    case account(UUID, String, String)
    case period(Period)

    enum Period: String, CaseIterable, Hashable {
        case thisMonth, lastMonth, lastThreeMonths
    }

    var id: String {
        switch self {
        case .category(let id, _, _): "category-\(id)"
        case .account(let id, _, _): "account-\(id)"
        case .period(let period): "period-\(period.rawValue)"
        }
    }

    /// Aynı türden ikinci token önerilmez (iki kategori "ve" ile hiçbir şey bulmaz).
    var kindKey: String {
        switch self {
        case .category: "category"
        case .account: "account"
        case .period: "period"
        }
    }

    var systemImage: String {
        switch self {
        case .category(_, _, let symbol), .account(_, _, let symbol): symbol
        case .period: "calendar"
        }
    }

    func title(calendar: Calendar) -> String {
        switch self {
        case .category(_, let name, _), .account(_, let name, _):
            return name
        case .period(.thisMonth):
            return String(localized: "Bu ay")
        case .period(.lastMonth):
            return String(localized: "Geçen ay")
        case .period(.lastThreeMonths):
            return String(localized: "Son 3 ay")
        }
    }

    func matches(_ transaction: LedgerTransaction, now: Date, calendar: Calendar) -> Bool {
        switch self {
        case .category(let id, _, _):
            return transaction.category?.id == id || transaction.category?.parent?.id == id
        case .account(let id, _, _):
            return transaction.account?.id == id || transaction.toAccount?.id == id
        case .period(let period):
            let current = LedgerMonth(containing: now, calendar: calendar)
            let interval: DateInterval
            switch period {
            case .thisMonth:
                interval = current.interval(in: calendar)
            case .lastMonth:
                interval = current.previous.interval(in: calendar)
            case .lastThreeMonths:
                let start = current.previous.previous.interval(in: calendar).start
                interval = DateInterval(start: start, end: current.interval(in: calendar).end)
            }
            return transaction.date >= interval.start && transaction.date < interval.end
        }
    }
}
