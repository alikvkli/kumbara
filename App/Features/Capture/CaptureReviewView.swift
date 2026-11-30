import CoreGraphics
import KumbaraCapture
import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// OCR önerilerinin onayı (REQ-C3…C6, specs/04 §3, specs/06 §6.5). Hiçbir öneri onaysız kaydedilmez (C5).
struct CaptureReviewView: View {
    let review: CaptureSession.Review
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if review.result.drafts.count > 1 {
                    MultiDraftReview(review: review)
                } else if let draft = review.result.drafts.first {
                    SingleDraftReview(review: review, suggestion: draft)
                } else {
                    ContentUnavailableView("Tutar bulunamadı", systemImage: "doc.text.magnifyingglass",
                                           description: Text("Görüntüde toplam tutar bulunamadı. İşlemi elle ekleyebilirsin."))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç", role: .cancel) { dismiss() }
                }
                // Geliştirici aracı (test korpusu, T3.1): kullanıcıya gösterilmez.
                #if DEBUG
                // Ekran görüntülerinde (UI testi) de görünmez.
                if !ProcessInfo.processInfo.arguments.contains("-ui-testing") {
                    ToolbarItem(placement: .secondaryAction) {
                        CorpusExportButton(lines: review.lines, kind: review.result.kind)
                    }
                }
                #endif
            }
        }
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 640)
        #endif
    }
}

// MARK: Tek taslak

private struct SingleDraftReview: View {
    let review: CaptureSession.Review
    let suggestion: CapturedDraft

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Query(filter: #Predicate<LedgerAccount> { !$0.isArchived }, sort: \LedgerAccount.sortIndex)
    private var accounts: [LedgerAccount]

    @State private var amountText = ""
    @State private var merchant = ""
    @State private var date = Date.now
    @State private var category: LedgerCategory?
    @State private var account: LedgerAccount?
    @State private var duplicate: LedgerEntry?
    @State private var isZoomed = false
    @State private var didLoad = false
    @State private var saveFailed = false
    @FocusState private var focus: Field?

    enum Field: Hashable { case amount, merchant, date }

    private var store: LedgerStore { LedgerStore(context: context) }

    private var draft: TransactionDraft {
        TransactionDraft(kind: suggestion.kind, amount: AmountParser(locale: locale).parse(amountText), date: date,
                         account: account?.ref, category: category?.ref, merchant: merchant)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let preview = review.preview {
                ReceiptPreview(image: preview, highlights: highlights)
                    .contentShape(.rect)
                    .onTapGesture { isZoomed = true }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(Text("Görüntüyü büyüt"))
                    .sheet(isPresented: $isZoomed) { CaptureImageViewer(image: preview, highlights: highlights) }
                    .overlay(alignment: .bottom) { chips.padding(12) }
                    .frame(maxHeight: 340)
            }
            Form {
                Section {
                    reviewField(lowConfidence: suggestion.amount?.isLowConfidence ?? true) {
                        HStack(alignment: .firstTextBaseline) {
                            AmountField("Tutar", text: $amountText)
                                .font(.title.weight(.semibold))
                                .monospacedDigit()
                                .focused($focus, equals: .amount)
                                .accessibilityIdentifier("review.amount")
                                #if os(iOS)
                                .keyboardType(.decimalPad)
                                #endif
                            Text(verbatim: (account?.currency ?? suggestion.currency).rawValue).foregroundStyle(.secondary)
                        }
                        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    }
                    reviewField(lowConfidence: suggestion.merchant?.isLowConfidence ?? true) {
                        TextField("Satıcı", text: $merchant).focused($focus, equals: .merchant)
                            .accessibilityIdentifier("review.merchant")
                    }
                    reviewField(lowConfidence: suggestion.date.isLowConfidence) {
                        DatePicker("Tarih", selection: $date).focused($focus, equals: .date)
                    }
                } footer: {
                    if let conflicts = suggestion.modelCheck?.conflicts, !conflicts.isEmpty {
                        // Çapraz kontrol (specs/04 §2.5): iki okuma uyuşmadı; neyin farklı olduğu söylenir.
                        if conflicts.contains(.amount) {
                            Text("Fiş iki ayrı yöntemle okundu ve tutarlar farklı çıktı. Fişteki TOPLAM satırına bakıp düzelt.")
                        } else {
                            Text("Fiş iki ayrı yöntemle okundu ve tarihler farklı çıktı. Fişteki tarihe bakıp düzelt.")
                        }
                    } else if (suggestion.amount?.isLowConfidence ?? true) || suggestion.date.isLowConfidence {
                        Text("Turuncu alanlar net okunamadı; fişe bakıp kontrol et.")
                    }
                }
                Section {
                    NavigationLink {
                        CategoryPicker(kind: CategoryKind(suggestion.kind) ?? .expense, selection: $category)
                    } label: {
                        LabeledContent("Kategori") { Text(verbatim: category?.path ?? "—") }
                    }
                    Picker("Hesap", selection: $account) {
                        ForEach(accounts) { Text(verbatim: $0.name).tag(Optional($0)) }
                    }
                    if let vat = suggestion.vat {
                        LabeledContent("KDV") { Text(verbatim: Money(vat, .TRY).formatted(locale: locale)).monospacedDigit() }
                    }
                }
                if let duplicate {
                    Section {
                        Label {
                            Text("Benzer bir kayıt var: \(duplicate.merchant ?? "—") · \(duplicate.amount.formatted(locale: locale)) · \(duplicate.date.formatted(date: .abbreviated, time: .omitted))")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                        .foregroundStyle(.orange)
                    } footer: {
                        Text("Yine de kaydedebilirsin.")
                    }
                }
            }
            .formStyle(.grouped)
            .keyboardDone()
        }
        .navigationTitle(review.result.kind == .notification ? "Bildirim" : "Fiş")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Onayla", action: save)
                    .primaryActionStyle()
                    .disabled(!draft.isValid)
            }
        }
        .alert("Kaydedilemedi", isPresented: $saveFailed) { Button("Tamam", role: .cancel) {} }
        .onChange(of: amountText) { _, _ in checkDuplicate() }
        .onChange(of: date) { _, _ in checkDuplicate() }
        .task {
            guard !didLoad else { return }
            didLoad = true
            load()
        }
    }

    private var highlights: [ReceiptPreview.Highlight] {
        var result: [ReceiptPreview.Highlight] = []
        if let amount = suggestion.amount { result += amount.boxes.map { .init(box: $0, lowConfidence: amount.isLowConfidence) } }
        if let merchant = suggestion.merchant { result += merchant.boxes.map { .init(box: $0, lowConfidence: merchant.isLowConfidence) } }
        result += suggestion.date.boxes.map { .init(box: $0, lowConfidence: suggestion.date.isLowConfidence) }
        return result
    }

    /// Görüntü üstünde yüzen alan kapsülleri: düzenlenen değeri gösterir, dokununca alanı odaklar (specs/06 §6.5).
    private var chips: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                chip(Text(verbatim: chipAmount), low: suggestion.amount?.isLowConfidence ?? true, field: .amount)
                chip(Text(date, format: .dateTime.day().month(.abbreviated)), low: suggestion.date.isLowConfidence, field: .date)
                chip(Text(verbatim: merchant.isEmpty ? "—" : merchant), low: suggestion.merchant?.isLowConfidence ?? true, field: .merchant)
            }
        }
    }

    /// Kapsülde tutar para birimiyle ve gruplu gösterilir ("₺1.249,90"); alan ise yazmaya uygun ham hâlde kalır.
    private var chipAmount: String {
        guard let value = AmountParser(locale: locale).parse(amountText) else { return "—" }
        return Money(value, account?.currency ?? suggestion.currency).formatted(locale: locale)
    }

    private func chip(_ label: Text, low: Bool, field: Field) -> some View {
        Button { focus = field } label: { label.lineLimit(1).monospacedDigit() }
            .buttonStyle(.glass)
            .overlay(Capsule().strokeBorder(Color.orange, lineWidth: low ? 1.5 : 0))
            .accessibilityHint(low ? Text("Emin değilim, kontrol et") : Text(""))
    }

    private func reviewField<Content: View>(lowConfidence: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .listRowBackground(lowConfidence ? Color.orange.opacity(0.12) : nil)
    }

    private func load() {
        if let amount = suggestion.amount?.value {
            amountText = AmountInput(locale: locale).text(amount, fractionDigits: 2...2)
        }
        merchant = suggestion.merchant?.value ?? ""
        date = suggestion.date.value
        account = (try? store.defaultAccount()) ?? accounts.first
        account = accountForPayment ?? account
        // Kullanıcının satıcı hafızası rehberin önerisinden önce gelir (REQ-L6).
        category = (try? store.suggestedCategory(forMerchant: merchant))
            ?? suggestion.categoryKey.flatMap { try? store.category(seedKey: $0) }
        if let category, category.kind != CategoryKind(suggestion.kind) { self.category = nil }
        focus = (suggestion.amount?.isLowConfidence ?? true) ? .amount : nil
        checkDuplicate()
    }

    /// Fişte ödeme yolu yazıyorsa ona uyan hesap; varsayılan zaten uyuyorsa ya da seçenek birden çoksa dokunulmaz
    /// (banka/kredi kartı fişten ayırt edilemez).
    private var accountForPayment: LedgerAccount? {
        let kinds: [AccountKind]
        switch suggestion.payment {
        case .card: kinds = [.card, .bank]
        case .cash: kinds = [.cash]
        case nil: return nil
        }
        if let account, kinds.contains(account.kind) { return nil }
        let matching = accounts.filter { kinds.contains($0.kind) && $0.currency == suggestion.currency }
        let cards = matching.filter { $0.kind == .card }
        return matching.count == 1 ? matching[0] : (cards.count == 1 ? cards[0] : nil)
    }

    private func checkDuplicate() {
        guard let amount = draft.amount else { duplicate = nil; return }
        duplicate = (try? store.entries(around: date))?.first {
            DuplicateCheck.isLikelyDuplicate(amount: amount, date: date, merchant: merchant, existing: $0, calendar: .current)
        }
    }

    private func save() {
        do {
            try store.save(draft, origin: .ocr)
            dismiss()
        } catch {
            saveFailed = true
        }
    }
}

// MARK: Çoklu taslak (banka listesi, REQ-C5)

fileprivate struct MultiDraftReview: View {
    let review: CaptureSession.Review
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var rows: [Row] = []
    @State private var account: LedgerAccount?
    @State private var didLoad = false
    @State private var saveFailed = false
    @Query(filter: #Predicate<LedgerAccount> { !$0.isArchived }, sort: \LedgerAccount.sortIndex)
    private var accounts: [LedgerAccount]

    struct Row: Identifiable, Hashable {
        let id: Int
        let kind: TransactionKind
        let boxes: [TextBox]
        var amount: Decimal?
        var merchant: String
        var date: Date
        /// Tarih ekranda okunamadı; kullanıcı düzenleyince kalkar.
        var isDateUncertain: Bool
        var category: LedgerCategory?
        var include: Bool
        var isDuplicate: Bool
    }

    private var store: LedgerStore { LedgerStore(context: context) }

    var body: some View {
        List {
            if let preview = review.preview {
                Section {
                    CaptureRegionView(image: preview, boxes: rows.flatMap(\.boxes), margin: 0.06, maxHeight: 300)
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                Picker("Hesap", selection: $account) {
                    ForEach(accounts) { Text(verbatim: $0.name).tag(Optional($0)) }
                }
            }
            Section {
                ForEach($rows) { $row in
                    HStack(spacing: 12) {
                        Toggle(isOn: $row.include) { Text("Ekle") }
                            .labelsHidden()
                            .accessibilityLabel(Text(verbatim: row.merchant.isEmpty ? String(localized: "Açıklama yok") : row.merchant))
                        NavigationLink(value: row.id) { label(row) }
                            .accessibilityIdentifier("review.row.\(row.id)")
                    }
                }
            } header: {
                Text("\(rows.count) hareket bulundu")
            } footer: {
                Text("Düzenlemek için harekete dokun. Daha önce kaydedilmiş olabilecekler seçili gelmez.")
            }
        }
        .navigationTitle("Hareketler")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationDestination(for: Int.self) { id in
            if let index = rows.firstIndex(where: { $0.id == id }) {
                CapturedRowEditor(row: $rows[index], preview: review.preview, currency: account?.currency ?? .TRY)
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Ekle (\(included.count))", action: save)
                    .primaryActionStyle()
                    .disabled(included.isEmpty || account == nil)
                    .accessibilityIdentifier("review.save")
            }
        }
        .alert("Bazı hareketler kaydedilemedi", isPresented: $saveFailed) { Button("Tamam", role: .cancel) {} }
        .onChange(of: rows.map { [$0.merchant, "\($0.amount ?? 0)", "\($0.date)"] }) { _, _ in refreshDuplicates() }
        .task {
            guard !didLoad else { return }
            didLoad = true
            account = (try? store.defaultAccount()) ?? accounts.first
            rows = review.result.drafts.enumerated().map { index, draft in
                let merchant = draft.merchant?.value ?? ""
                let category = draft.kind == .transfer ? nil
                    : ((try? store.suggestedCategory(forMerchant: merchant)) ?? draft.categoryKey.flatMap { try? store.category(seedKey: $0) })
                var row = Row(id: index, kind: draft.kind, boxes: draft.amount?.boxes ?? [], amount: draft.amount?.value,
                              merchant: merchant, date: draft.date.value, isDateUncertain: draft.date.isLowConfidence,
                              category: category, include: true, isDuplicate: false)
                row.isDuplicate = isDuplicate(row)
                row.include = !row.isDuplicate
                return row
            }
        }
    }

    private var included: [Row] { rows.filter { $0.include && ($0.amount ?? 0) > 0 } }

    private func label(_ row: Row) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: row.merchant.isEmpty ? String(localized: "Açıklama yok") : row.merchant).lineLimit(2)
                HStack(spacing: 4) {
                    Text(row.date, format: .dateTime.day().month(.abbreviated))
                    if row.isDateUncertain { Text("· tarihi kontrol et").foregroundStyle(.orange) }
                    if let category = row.category { Text(verbatim: "· \(category.name)") }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                if row.isDuplicate {
                    Text("Daha önce kaydedilmiş olabilir").font(.footnote).foregroundStyle(.orange)
                }
            }
            Spacer()
            if let amount = row.amount { AmountText(Money(amount, account?.currency ?? .TRY), kind: row.kind) }
        }
    }

    private func isDuplicate(_ row: Row) -> Bool {
        guard let amount = row.amount else { return false }
        return ((try? store.entries(around: row.date)) ?? []).contains {
            DuplicateCheck.isLikelyDuplicate(amount: amount, date: row.date, merchant: row.merchant, existing: $0, calendar: .current)
        }
    }

    /// Düzenlenen satırda uyarı güncellenir; kullanıcının ekleme seçimi değiştirilmez.
    private func refreshDuplicates() {
        for index in rows.indices {
            let duplicate = isDuplicate(rows[index])
            if rows[index].isDuplicate != duplicate { rows[index].isDuplicate = duplicate }
        }
    }

    private func save() {
        guard let account else { return }
        var failed: Set<Int> = []
        for row in included {
            guard let amount = row.amount else { continue }
            let category = row.category.flatMap { CategoryKind(row.kind) == $0.kind ? $0 : nil }
            let draft = TransactionDraft(kind: row.kind, amount: amount, date: row.date,
                                         account: account.ref, category: category?.ref, merchant: row.merchant)
            do { try store.save(draft, origin: .ocr) } catch { failed.insert(row.id) }
        }
        guard failed.isEmpty else {
            // Kaydedilenler listeden çıkar ki ikinci denemede iki kez eklenmesin.
            rows.removeAll { $0.include && !failed.contains($0.id) }
            saveFailed = true
            return
        }
        dismiss()
    }
}

/// Okunan bir hareketin düzenlenmesi; üstte yalnız o satırın görüntüsü durur.
private struct CapturedRowEditor: View {
    @Binding var row: MultiDraftReview.Row
    let preview: CGImage?
    let currency: CurrencyCode
    @Environment(\.locale) private var locale
    @State private var amountText = ""
    @State private var didLoad = false

    var body: some View {
        Form {
            if let preview, !row.boxes.isEmpty {
                Section {
                    CaptureRegionView(image: preview, boxes: row.boxes, margin: 0.06, maxHeight: 180, showsZoomIcon: false)
                        .listRowInsets(EdgeInsets())
                }
            }
            Section {
                HStack(alignment: .firstTextBaseline) {
                    AmountField("Tutar", text: $amountText)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .accessibilityIdentifier("row.amount")
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Text(verbatim: currency.rawValue).foregroundStyle(.secondary)
                }
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                TextField("Satıcı", text: $row.merchant).accessibilityIdentifier("row.merchant")
                DatePicker("Tarih", selection: Binding(
                    get: { row.date }, set: { row.date = $0; row.isDateUncertain = false }), displayedComponents: .date)
                NavigationLink {
                    CategoryPicker(kind: CategoryKind(row.kind) ?? .expense, selection: $row.category)
                } label: {
                    LabeledContent("Kategori") { Text(verbatim: row.category?.path ?? "—") }
                }
            } footer: {
                if row.isDateUncertain { Text("Bu hareketin tarihi ekranda görünmüyor; üstteki harekete bakılarak tahmin edildi.") }
            }
        }
        .formStyle(.grouped)
        .keyboardDone()
        .navigationTitle("Hareketi düzenle")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: amountText) { _, text in
            guard didLoad else { return }
            row.amount = AmountParser(locale: locale).parse(text)
        }
        .onAppear {
            guard !didLoad else { return }
            amountText = row.amount.map { AmountInput(locale: locale).text($0, fractionDigits: 2...2) } ?? ""
            didLoad = true
        }
    }
}

// MARK: Görüntü + kanıt çerçeveleri

struct ReceiptPreview: View {
    struct Highlight: Hashable {
        let box: TextBox
        let lowConfidence: Bool
    }

    let image: CGImage
    let highlights: [Highlight]
    /// Boş kalan yanlar görüntünün bulanık hâliyle dolsun mu.
    var fillsSides = true

    var body: some View {
        GeometryReader { geometry in
            let size = fittedSize(in: geometry.size)
            let origin = CGPoint(x: (geometry.size.width - size.width) / 2, y: (geometry.size.height - size.height) / 2)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
                ForEach(highlights, id: \.self) { highlight in
                    Rectangle()
                        .strokeBorder(highlight.lowConfidence ? Color.orange : Color.accentColor, lineWidth: 2)
                        .frame(width: highlight.box.width * size.width + 8, height: highlight.box.height * size.height + 6)
                        .offset(x: highlight.box.x * size.width - 4, y: highlight.box.y * size.height - 3)
                }
            }
            .frame(width: size.width, height: size.height)
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
            .offset(x: origin.x, y: origin.y)
        }
        // Boş kalan yanlar düz bir kutu yerine görüntünün bulanık hâliyle dolar (Fotoğraflar'daki gibi);
        // ön izleme ekran genişliğinde bütün bir yüzey olarak okunur.
        .background {
            if fillsSides {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 28, opaque: true)
                    .overlay(Color.black.opacity(0.12))
                    .accessibilityHidden(true)
            }
        }
        .clipped()
        .accessibilityLabel(Text("Fiş görüntüsü; tanınan alanlar çerçeveli"))
    }

    private func fittedSize(in container: CGSize) -> CGSize {
        let ratio = CGFloat(image.width) / CGFloat(max(image.height, 1))
        let width = min(container.width, container.height * ratio)
        return CGSize(width: width, height: width / ratio)
    }
}

/// Gerçek fişlerden test korpusu toplamak için OCR çıktısını paylaş (T3.1).
private struct CorpusExportButton: View {
    let lines: [TextLine]
    let kind: DocumentKind

    var body: some View {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kumbara-ocr-\(kind.rawValue).json")
        let _ = try? CorpusExport.json(lines: lines, description: "").write(to: url)
        ShareLink(item: url) {
            Label("OCR çıktısını paylaş", systemImage: "square.and.arrow.up")
        }
    }
}
