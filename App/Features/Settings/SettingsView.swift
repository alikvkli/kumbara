import KumbaraCapture
import KumbaraCore
import SwiftUI

/// Ayarlar. iOS'ta sayfa, macOS'ta `Settings` sahnesi.
struct SettingsView: View {
    @Environment(StoreHost.self) private var host
    #if os(macOS)
    @AppStorage("menubar.enabled") private var showsMenuBar = true
    #endif
    @AppStorage(SettingsKey.priceKind) private var priceKind: PriceKind = .bid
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
            } header: {
                Text("İşlem ekleme")
            } footer: {
                Text("O saatte sık harcadığın yerler. Konum kullanılmaz.")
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
                        LabeledContent {
                            if let problem = host.syncProblem {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .foregroundStyle(.orange)
                                    .accessibilityLabel(Text(problem.title))
                            }
                        } label: {
                            Label("iCloud", systemImage: "icloud")
                        }
                    }
                }
                NavigationLink {
                    NearbySyncView()
                } label: {
                    Label("Yakındaki cihazla eşitle", systemImage: "laptopcomputer.and.iphone")
                }
                .accessibilityIdentifier("settings.nearby")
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
                    AdvancedSettingsView()
                } label: {
                    Label("Gelişmiş", systemImage: "slider.horizontal.3")
                }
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

/// Ayarlar › Gelişmiş: varsayılanı çoğu kişiye uyan, nadiren değişen seçenekler.
struct AdvancedSettingsView: View {
    #if os(iOS)
    @AppStorage(LiveReceiptScanner.settingKey) private var liveScan = false
    #endif
    @AppStorage(SettingsKey.costMethod) private var costMethod: CostMethod = .averageCost
    @AppStorage(SettingsKey.smartCheck) private var smartCheck = true

    var body: some View {
        Form {
            Section {
                Picker("Kâr hesabı", selection: $costMethod) {
                    ForEach(CostMethod.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } header: {
                Text("Birikim")
            }
            Section {
                Toggle("Akıllı kontrol", isOn: $smartCheck)
                    .disabled(!SmartReader.isAvailable)
            } header: {
                Text("Fiş okuma")
            } footer: {
                if SmartReader.isAvailable {
                    Text("Fiş, Apple Intelligence ile cihazında ikinci kez okunur; sonuç farklıysa uyarı görürsün.")
                } else {
                    Text("Apple Intelligence gerekir; bu cihazda kullanılamıyor.")
                }
            }
            #if os(iOS)
            Section {
                Toggle("Anında fiş okuma", isOn: $liveScan)
                    .disabled(!LiveReceiptScanner.isAvailable)
            } footer: {
                if LiveReceiptScanner.isAvailable {
                    Text("Toplam tutar, fotoğraf çekmeden ekranda belirir.")
                } else {
                    Text("Bu cihazda kullanılamıyor.")
                }
            }
            #endif
        }
        .formStyle(.grouped)
        .navigationTitle("Gelişmiş")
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
