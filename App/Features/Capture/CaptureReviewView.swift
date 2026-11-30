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
        // Kullanıcının satıcı hafızası rehberin önerisinden önce gelir (REQ-L6).
        category = (try? store.suggestedCategory(forMerchant: merchant))
            ?? suggestion.categoryKey.flatMap { try? store.category(seedKey: $0) }
        if let category, category.kind != CategoryKind(suggestion.kind) { self.category = nil }
        focus = (suggestion.amount?.isLowConfidence ?? true) ? .amount : nil
        checkDuplicate()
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

private struct MultiDraftReview: View {
    let review: CaptureSession.Review
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var rows: [Row] = []
    @State private var account: LedgerAccount?
    @State private var didLoad = false
    @State private var showsImage = false
    @Query(filter: #Predicate<LedgerAccount> { !$0.isArchived }, sort: \LedgerAccount.sortIndex)
    private var accounts: [LedgerAccount]

    /// Onaydaki bir hareket; dokunup düzenlenebilir.
    struct Row: Identifiable {
        let id = UUID()
        var kind: TransactionKind
        var amount: Decimal
        var merchant: String
        var date: Date
        /// Tarih görüntüden okunamadı (bugün varsayıldı).
        var dateIsUncertain: Bool
        var category: LedgerCategory?
        var include: Bool
        var isDuplicate: Bool
        let boxes: [TextBox]

        var signed: Decimal { kind == .income ? amount : -amount }
    }

    private var store: LedgerStore { LedgerStore(context: context) }
    private var selected: [Row] { rows.filter(\.include) }

    var body: some View {
        List {
            Section {
                Picker("Hesap", selection: $account) {
                    ForEach(accounts) { account in
                        Label { Text(verbatim: account.name) } icon: { Image(systemName: account.kind.systemImage) }
                            .tag(Optional(account))
                    }
                }
            } footer: {
                Text("Seçtiğin hareketler bu hesaba yazılır.")
            }

            Section {
                ForEach($rows) { $row in
                    RowView(row: $row)
                }
            } header: {
                HStack {
                    Text("\(rows.count) hareket")
                    Spacer()
                    Button(selected.count == rows.count ? "Hiçbirini seçme" : "Tümünü seç") {
                        let all = selected.count != rows.count
                        for index in rows.indices { rows[index].include = all }
                    }
                    .font(.footnote.weight(.semibold))
                    .textCase(nil)
                }
            } footer: {
                totals
            }
        }
        .navigationTitle("Hesap hareketleri")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if review.preview != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Görüntü", systemImage: "photo") { showsImage = true }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(selected.isEmpty ? "Ekle" : "Ekle (\(selected.count))", action: save)
                    .primaryActionStyle()
                    .disabled(selected.isEmpty || account == nil)
            }
        }
        .sheet(isPresented: $showsImage) {
            if let preview = review.preview {
                NavigationStack {
                    ReceiptPreview(image: preview, highlights: rows.flatMap(\.boxes).map { .init(box: $0, lowConfidence: false) })
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Görüntü")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Kapat") { showsImage = false }
                            }
                        }
                }
            }
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            account = (try? store.defaultAccount()) ?? accounts.first
            rows = review.result.drafts.compactMap { draft in
                guard let amount = draft.amount?.value else { return nil }
                let merchant = draft.merchant?.value ?? ""
                let category = draft.kind == .transfer ? nil
                    : ((try? store.suggestedCategory(forMerchant: merchant)) ?? draft.categoryKey.flatMap { try? store.category(seedKey: $0) })
                let duplicate = ((try? store.entries(around: draft.date.value)) ?? []).contains {
                    DuplicateCheck.isLikelyDuplicate(amount: amount, date: draft.date.value, merchant: merchant,
                                                     existing: $0, calendar: .current)
                }
                return Row(kind: draft.kind, amount: amount, merchant: merchant, date: draft.date.value,
                           dateIsUncertain: draft.date.isLowConfidence, category: category,
                           include: !duplicate, isDuplicate: duplicate, boxes: draft.amount?.boxes ?? [])
            }
        }
    }

    /// Seçililerin toplamı: "Çıkış −₺42.131,86 · Giriş +₺172.090,28".
    @ViewBuilder
    private var totals: some View {
        let out = selected.filter { $0.kind != .income }.map(\.amount).reduce(0, +)
        let into = selected.filter { $0.kind == .income }.map(\.amount).reduce(0, +)
        VStack(alignment: .leading, spacing: 4) {
            if !selected.isEmpty {
                HStack(spacing: 4) {
                    if out > 0 { Text("Çıkış \(Money(-out, .TRY).formatted(locale: locale))") }
                    if out > 0 && into > 0 { Text(verbatim: "·") }
                    if into > 0 { Text("Giriş \(Money(into, .TRY).formatted(locale: locale, sign: .always))") }
                }
                .monospacedDigit()
                .foregroundStyle(.primary)
            }
            Text("Düzeltmek için harekete dokun. Daha önce kaydedilmiş olabilecekler seçili gelmez.")
        }
    }

    private func save() {
        guard let account else { return }
        for row in selected {
            let category = row.category.flatMap { CategoryKind(row.kind) == $0.kind ? $0 : nil }
            let draft = TransactionDraft(kind: row.kind, amount: row.amount, date: row.date,
                                         account: account.ref, category: category?.ref, merchant: row.merchant)
            _ = try? store.save(draft, origin: .ocr)
        }
        dismiss()
    }

    /// Solda seçim işareti (ayrı dokunma hedefi), satırın geri kalanı düzenlemeye götürür.
    private struct RowView: View {
        @Binding var row: Row

        var body: some View {
            HStack(spacing: 12) {
                Button {
                    row.include.toggle()
                } label: {
                    Image(systemName: row.include ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(row.include ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(row.include ? "Seçili" : "Seçili değil"))

                NavigationLink {
                    RowEditor(row: $row)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: row.merchant.isEmpty ? String(localized: "Açıklama yok") : row.merchant)
                                .lineLimit(1)
                                .foregroundStyle(row.merchant.isEmpty ? .secondary : .primary)
                            detail
                        }
                        Spacer(minLength: 8)
                        AmountText(Money(row.amount, .TRY), kind: row.kind)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }
            .opacity(row.include ? 1 : 0.55)
        }

        /// "30 Kas · Ulaşım"; tarih okunamadıysa turuncu ve ünlemli, olası tekrar ayrıca belirtilir.
        private var detail: some View {
            HStack(spacing: 4) {
                if row.dateIsUncertain {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                        .accessibilityLabel(Text("Tarih okunamadı"))
                }
                Text(row.date, format: .dateTime.day().month(.abbreviated))
                    .foregroundStyle(row.dateIsUncertain ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                if let category = row.category {
                    Text(verbatim: "· \(category.name)")
                }
                if row.isDuplicate {
                    Text("· kayıtlı olabilir").foregroundStyle(.orange)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    /// Tek hareketin düzeltilmesi: açıklama, tutar, tür, tarih, kategori.
    private struct RowEditor: View {
        @Binding var row: Row
        @Environment(\.locale) private var locale
        @State private var amountText = ""
        @State private var didLoad = false

        var body: some View {
            Form {
                Section {
                    TextField("Açıklama", text: $row.merchant)
                    LabeledContent("Tutar") {
                        AmountField("Tutar", text: $amountText)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            #if os(iOS)
                            .keyboardType(.decimalPad)
                            #endif
                    }
                    Picker("Tür", selection: $row.kind) {
                        Text("Gider").tag(TransactionKind.expense)
                        Text("Gelir").tag(TransactionKind.income)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    DatePicker("Tarih", selection: Binding(get: { row.date }, set: { row.date = $0; row.dateIsUncertain = false }),
                               displayedComponents: .date)
                    NavigationLink {
                        CategoryPicker(kind: CategoryKind(row.kind) ?? .expense, selection: $row.category)
                    } label: {
                        LabeledContent("Kategori") {
                            if let category = row.category {
                                Label { Text(verbatim: category.name) } icon: {
                                    CategoryBadge(systemImage: category.resolvedSymbol, color: category.color.color)
                                }
                            } else {
                                Text("Seçilmedi")
                            }
                        }
                    }
                } footer: {
                    if row.dateIsUncertain {
                        Text("Tarih görüntüden okunamadı; bugün varsayıldı.")
                    }
                }
            }
            .formStyle(.grouped)
            .keyboardDone()
            .navigationTitle("Hareket")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .task {
                guard !didLoad else { return }
                didLoad = true
                amountText = row.amount.formatted(.number.locale(locale).precision(.fractionLength(2)))
            }
            .onChange(of: amountText) { _, text in
                if let value = AmountParser(locale: locale).parse(text), value > 0 { row.amount = value }
            }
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
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFill()
                .blur(radius: 28, opaque: true)
                .overlay(Color.black.opacity(0.12))
                .accessibilityHidden(true)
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
