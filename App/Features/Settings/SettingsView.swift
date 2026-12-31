import KumbaraCapture
import KumbaraCore
import SwiftUI

/// Ayarlar. iOS'ta sayfa, macOS'ta `Settings` sahnesi.
struct SettingsView: View {
    #if os(iOS)
    @AppStorage(LiveReceiptScanner.settingKey) private var liveScan = false
    #endif
    #if os(macOS)
    @AppStorage("menubar.enabled") private var showsMenuBar = true
    #endif
    @AppStorage(SettingsKey.priceKind) private var priceKind: PriceKind = .bid
    @AppStorage(SettingsKey.costMethod) private var costMethod: CostMethod = .averageCost
    @AppStorage(SettingsKey.smartCheck) private var smartCheck = true
    @AppStorage(SettingsKey.reportNotification) private var reportNotification = true
    @AppStorage(SettingsKey.quickSuggestions) private var quickSuggestions = true

    var body: some View {
        // Sıra: en sık açılan veriler üstte; ardından bölüm bölüm tercihler; gizlilik ve yedek en altta.
        Form {
            Section {
                NavigationLink {
                    AccountsView()
                } label: {
                    Label("Hesaplar", systemImage: "wallet.bifold")
                }
                NavigationLink {
                    CategoriesView()
                } label: {
                    Label("Kategoriler", systemImage: "tag")
                }
                NavigationLink {
                    RecurringRulesView()
                } label: {
                    Label("Tekrarlayan işlemler", systemImage: "arrow.triangle.2.circlepath")
                }
            } header: {
                Text("Verilerin")
            }
            Section {
                Picker("Birikimin değeri", selection: $priceKind) {
                    ForEach(PriceKind.allCases, id: \.self) { Text($0.valueLabel).tag($0) }
                }
                Picker("Kâr hesabı", selection: $costMethod) {
                    ForEach(CostMethod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                NavigationLink {
                    PriceAlertsView()
                } label: {
                    Text("Fiyat alarmları")
                }
            } header: {
                Text("Birikim")
            } footer: {
                Text("Bozdurma fiyatı: birikimini bugün satsan eline geçecek tutar.")
            }
            Section {
                Toggle("Hızlı ekleme önerileri", isOn: $quickSuggestions)
                Toggle("Akıllı kontrol", isOn: $smartCheck)
                    .disabled(!SmartReader.isAvailable)
                #if os(iOS)
                Toggle("Anında fiş okuma", isOn: $liveScan)
                    .disabled(!LiveReceiptScanner.isAvailable)
                #endif
            } header: {
                Text("İşlem ekleme ve fiş okuma")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Öneriler: o saatte sık harcadığın yerler. Konum kullanılmaz.")
                    if SmartReader.isAvailable {
                        Text("Akıllı kontrol: fiş, Apple Intelligence ile cihazında ikinci kez okunur; sonuç farklıysa uyarı görürsün.")
                    } else {
                        Text("Akıllı kontrol için Apple Intelligence gerekir; bu cihazda kullanılamıyor.")
                    }
                    #if os(iOS)
                    if LiveReceiptScanner.isAvailable {
                        Text("Anında fiş okuma: toplam tutar, fotoğraf çekmeden ekranda belirir.")
                    } else {
                        Text("Anında fiş okuma bu cihazda kullanılamıyor.")
                    }
                    #endif
                }
            }
            Section {
                Toggle("Aylık rapor bildirimi", isOn: $reportNotification)
                    .onChange(of: reportNotification) { _, enabled in
                        Reminders.scheduleMonthlyReport(enabled: enabled)
                        if enabled { Reminders.requestAuthorizationIfNeeded() }
                    }
            } header: {
                Text("Bildirimler")
            } footer: {
                Text("Her ayın 1'inde, kapanan ayın raporu hazır olunca gelir.")
            }
            Section {
                NavigationLink {
                    LockSettingsView()
                } label: {
                    Label("Kilit", systemImage: "lock")
                }
                if ICloudSync.isAvailableInBuild {
                    NavigationLink {
                        ICloudSettingsView()
                    } label: {
                        Label("iCloud", systemImage: "icloud")
                    }
                }
                NavigationLink {
                    DataExchangeView()
                } label: {
                    Label("Dışa aktar ve yedekle", systemImage: "externaldrive")
                }
            } header: {
                Text("Gizlilik ve yedek")
            }
            #if os(macOS)
            Section {
                Toggle("Menü çubuğunda göster", isOn: $showsMenuBar)
            } footer: {
                Text("Gram altın fiyatı menü çubuğunda; tıklayınca fiyatlar ve hızlı ekleme.")
            }
            #endif
            Section {
                NavigationLink {
                    AboutView()
                } label: {
                    Label("Hakkında", systemImage: "info.circle")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Ayarlar")
    }
}

/// Sürüm, gizlilik ve veri kaynakları. Kaynak adları yalnız burada, atıf için yer alır;
/// ana arayüzde fiyatın tazeliği gösterilir (REQ-M3).
struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Sürüm", value: version)
            } footer: {
                Text("Kumbara'nın sunucusu yok. Kayıtların cihazında, iCloud eşitlemesini açarsan kendi iCloud hesabında da durur; fiş görüntüleri de cihazında okunur.")
            }
            Section {
                LabeledContent("Altın ve döviz", value: "Truncgil Finans")
                LabeledContent("Ons fiyatı", value: "gold-api.com")
                LabeledContent("Resmî kur", value: "TCMB")
                LabeledContent("Yedek kur", value: "Frankfurter (ECB)")
                LabeledContent("Kripto", value: "CoinGecko")
            } header: {
                Text("Veri kaynakları")
            } footer: {
                Text("Fiyatlar ücretsiz, herkese açık kaynaklardan alınır ve bilgi amaçlıdır; kuyumcu ve banka fiyatları farklı olabilir.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Hakkında")
    }
}
