import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// İlk açılış kurulumu (specs/06 §10 "Başlarken"): banka hesabı, kredi kartı ve maaş.
///
/// Kart limiti/ekstresi, Ödemeler'deki "maaşa N gün" ve günlük hak bu bilgilere dayanır; boş
/// ekranlarla tek tek karşılaşmak yerine tek sade form. İllüstrasyon, selamlama, adım sayacı yok
/// (specs/06 §9). Her alan isteğe bağlı; "Atla" hiçbir şey oluşturmaz. Sonradan Ayarlar › Hesaplar
/// ve Tekrarlayan işlemler'den değiştirilir.
struct SetupView: View {
    let finish: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(StoreHost.self) private var host

    /// "iCloud'dan devam et" seçildi; form yerine indirme durumu görünür.
    @State private var isRestoring = false
    @State private var isPickingBackup = false
    @State private var backupError: String?
    @State private var hasBank = false
    @State private var bankName = String(localized: "Banka")
    @State private var bankBalance = ""
    @State private var hasCard = false
    @State private var cardName = String(localized: "Kredi kartı")
    @State private var statementDay: Int?
    @State private var paymentDueDay: Int?
    @State private var cardLimit = ""
    @State private var salary = ""
    @State private var salaryDay = 1
    @State private var saveFailed = false

    private var parser: AmountParser { AmountParser(locale: locale) }
    private var salaryAmount: Decimal? { parser.parse(salary).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        SoftEdgeStack {
            if isRestoring {
                ICloudRestoreView(setUpAsNew: { isRestoring = false }, finish: finish)
            } else {
                form
            }
        }
        .onChange(of: host.restore) { _, state in
            if isRestoring, state == .found { finish() }
        }
    }

    private var form: some View {
        Form {
            if ICloudSync.isAvailableInBuild, !ICloudSync.isEnabled {
                Section {
                    Button {
                        isRestoring = true
                        Task { await host.restoreFromICloud() }
                    } label: {
                        Label("iCloud'dan devam et", systemImage: "icloud.and.arrow.down")
                    }
                    .accessibilityIdentifier("setup.icloud")
                } footer: {
                    Text("Kumbara'yı başka cihazında kullanıyorsan kayıtların gelir ve iCloud eşitlemesi bu cihazda açılır.")
                }
            }

            // iCloud'da yer ya da hesap yoksa kayıtlar dosyayla taşınır (specs/06 §10).
            Section {
                Button {
                    isPickingBackup = true
                } label: {
                    Label("Yedekten devam et…", systemImage: "arrow.counterclockwise")
                }
                .accessibilityIdentifier("setup.backup")
                .fileImporter(isPresented: $isPickingBackup, allowedContentTypes: [.json], onCompletion: restoreBackup)
                .alert("Yedek yüklenemedi", isPresented: Binding(get: { backupError != nil }, set: { if !$0 { backupError = nil } }),
                       presenting: backupError) { _ in
                    Button("Tamam", role: .cancel) {}
                } message: { Text(verbatim: $0) }
            } footer: {
                Text("iCloud kullanmıyorsan: öteki cihazında Ayarlar › Dışa aktar ve yedekle › \"Tam yedek al\" de, dosyayı AirDrop ile gönder ve burada seç.")
            }

            Section {
                Toggle("Banka hesabım var", isOn: $hasBank.animation())
                if hasBank {
                    textField("Hesap adı", text: $bankName)
                    amountField("Şu anki bakiye", text: $bankBalance, prompt: "0")
                }
            } header: {
                Text("Hesapların")
            } footer: {
                Text("Nakit hesabı hazır. Bakiye, işlemlerinden önceki tutardır; bilmiyorsan boş bırak.")
            }

            Section {
                Toggle("Kredi kartım var", isOn: $hasCard.animation())
                if hasCard {
                    textField("Kart adı", text: $cardName)
                    Picker("Ekstre kesim günü", selection: $statementDay.animation()) {
                        Text("Belirtilmedi").tag(Int?.none)
                        ForEach(1...31, id: \.self) { Text(verbatim: "\($0)").tag(Int?.some($0)) }
                    }
                    // Kesim günü yokken pasif seçici iki satıra taşıp kafa karıştırıyordu; seçilince çıkar.
                    if statementDay != nil {
                        Picker("Son ödeme günü", selection: $paymentDueDay) {
                            Text("Kesimden 10 gün sonra").tag(Int?.none)
                            ForEach(1...31, id: \.self) { Text(verbatim: "\($0)").tag(Int?.some($0)) }
                        }
                    }
                    amountField("Kart limiti", text: $cardLimit, prompt: String(localized: "İsteğe bağlı"))
                }
            } footer: {
                if hasCard {
                    Text("Kesim günüyle ekstre borcu ve son ödeme Ödemeler'de görünür; limitle kalan limit hesaplanır.")
                }
            }

            Section {
                amountField("Aylık net maaş", text: $salary, prompt: String(localized: "İsteğe bağlı"))
                if salaryAmount != nil {
                    Picker("Maaş günü", selection: $salaryDay) {
                        ForEach(1...31, id: \.self) { Text(verbatim: "\($0)").tag($0) }
                    }
                }
            } header: {
                Text("Gelir")
            } footer: {
                if salaryAmount != nil {
                    Text("Her ay bu gün onayına bir maaş taslağı gelir; onaylamadan kesinleşmez. \(hasBank ? bankName : String(localized: "Nakit")) hesabına yazılır.")
                } else {
                    Text("Maaşı girersen Ödemeler'de \"maaşa kaç gün\" kaldığı ve ay sonu bakiyen görünür.")
                }
            }
        }
        .formStyle(.grouped)
        .keyboardDone()
        .navigationTitle("Başlarken")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Atla", action: finish)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Başla", action: save)
                    .primaryActionStyle()
                    .accessibilityIdentifier("setup.start")
            }
        }
        .alert("Kaydedilemedi", isPresented: $saveFailed) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text("Bilgiler kaydedilemedi. Ayarlar › Hesaplar'dan elle ekleyebilirsin.")
        }
    }

    /// Etiket solda, değer sağda: alan doluyken de ne olduğu görünür (form'da TextField başlığı
    /// yalnız yer tutucu olarak çıkar ve yazınca kaybolur). macOS başlığı ayrıca yazdığından gizlenir.
    private func textField(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
        }
    }

    private func amountField(_ title: LocalizedStringKey, text: Binding<String>, prompt: String) -> some View {
        LabeledContent(title) {
            AmountField(title, text: text, prompt: Text(verbatim: prompt))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
        }
    }

    private func restoreBackup(_ result: Result<URL, any Error>) {
        guard case let .success(url) = result, let data = DataExchangeView.read(url) else {
            backupError = String(localized: "Yedek dosyası açılamadı.")
            return
        }
        do {
            try ExchangeStore(context: context).restoreAtSetup(data, isSyncing: ICloudSync.isEnabled, locale: locale)
            finish()
        } catch ExchangeStore.RestoreError.newerVersion {
            backupError = String(localized: "Bu yedek daha yeni bir sürümden. Açmak için Kumbara'yı güncelle.")
        } catch {
            backupError = String(localized: "Dosya bir Kumbara yedeği değil ya da bozuk.")
        }
    }

    private func save() {
        do {
            let existing = try context.fetch(FetchDescriptor<LedgerAccount>())
            var index = (existing.map(\.sortIndex).max() ?? 0) + 1
            var salaryAccount = existing.first { $0.kind == .cash && !$0.isArchived }

            if hasBank {
                let name = bankName.trimmingCharacters(in: .whitespaces)
                let bank = LedgerAccount(name: name.isEmpty ? String(localized: "Banka") : name, kind: .bank, currency: .TRY,
                                         openingBalance: parser.parse(bankBalance) ?? 0, sortIndex: index)
                context.insert(bank)
                salaryAccount = bank
                index += 1
            }
            if hasCard {
                let name = cardName.trimmingCharacters(in: .whitespaces)
                let card = LedgerAccount(name: name.isEmpty ? String(localized: "Kredi kartı") : name, kind: .card,
                                         currency: .TRY, sortIndex: index)
                card.statementDay = statementDay
                card.paymentDueDay = statementDay == nil ? nil : paymentDueDay
                card.creditLimit = parser.parse(cardLimit)
                context.insert(card)
            }
            if let amount = salaryAmount {
                let start = nextOccurrence(of: salaryDay)
                let rule = RecurringRule(kind: .income, amount: amount, frequency: .monthly(day: salaryDay), start: start)
                rule.account = salaryAccount
                rule.category = try LedgerStore(context: context).category(seedKey: "salary")
                // İlk vade `start`; ondan önceki gün "üretilmiş" sayılır ki geçmiş için taslak çıkmasın.
                rule.lastDue = calendar.date(byAdding: .day, value: -1, to: start)
                context.insert(rule)
                Reminders.requestAuthorizationIfNeeded()
            }
            try context.save()
            finish()
        } catch {
            saveFailed = true
        }
    }

    /// Bugün ya da sonrasında ayın `day`. günü; kısa aylarda ayın son günü.
    private func nextOccurrence(of day: Int) -> Date {
        let today = calendar.startOfDay(for: .now)
        for offset in 0..<2 {
            guard let month = calendar.date(byAdding: .month, value: offset, to: today),
                  let range = calendar.range(of: .day, in: .month, for: month) else { continue }
            var components = calendar.dateComponents([.year, .month], from: month)
            components.day = min(day, range.count)
            if let date = calendar.date(from: components), date >= today { return date }
        }
        return today
    }
}

/// İlk açılışta kurulumu bir kez sunar. Daha önce kayıt girilmiş (güncellemeyle gelen) kullanıcıya
/// gösterilmez, yalnız "tamamlandı" işaretlenir. UI testlerinde açılmaz; yalnız ekran görüntüsü testi
/// `-show-setup` ile açtırır.
struct SetupGate: ViewModifier {
    @Environment(\.modelContext) private var context
    @AppStorage(SettingsKey.setupDone) private var setupDone = false
    @State private var isPresenting = false

    func body(content: Content) -> some View {
        content
            .task {
                if ProcessInfo.processInfo.arguments.contains("-show-setup") {
                    isPresenting = true
                    return
                }
                guard !setupDone, !ProcessInfo.processInfo.arguments.contains("-ui-testing") else { return }
                // iCloud açıkken veri henüz inmemiş olabilir; kurulum mükerrer hesap açtırmasın.
                if ICloudSync.isEnabled { setupDone = true; return }
                let transactions = (try? context.fetchCount(FetchDescriptor<LedgerTransaction>())) ?? 0
                let accounts = (try? context.fetchCount(FetchDescriptor<LedgerAccount>())) ?? 0
                if transactions == 0 && accounts <= 1 {
                    isPresenting = true
                } else {
                    setupDone = true
                }
            }
            .sheet(isPresented: $isPresenting, onDismiss: { setupDone = true }) {
                SetupView { isPresenting = false }
                    #if os(macOS)
                    .frame(minWidth: 460, minHeight: 520)
                    #endif
            }
    }
}
