import Foundation
import KumbaraData
import SwiftUI

/// iCloud eşitleme ayarı (REQ-X2, specs/09 §1). Varsayılan kapalı. Kod her derlemede vardır ama
/// eşitleme yalnız `ICLOUD` derleme bayrağıyla (iCloud yetkisi + Team ID ile imzalı derleme) açılabilir;
/// bayraksız derlemede ayar görünmez ve depo her zaman yalnız cihazdadır.
enum ICloudSync {
    static let enabledKey = "sync.iCloud"

    /// Bu derlemede iCloud kullanılabilir mi (yetki ile imzalandı mı).
    static var isAvailableInBuild: Bool {
        #if ICLOUD
        true
        #else
        false
        #endif
    }

    static var isEnabled: Bool { isAvailableInBuild && UserDefaults.standard.bool(forKey: enabledKey) }

    /// Cihazda bir iCloud hesabı açık mı. `ubiquityIdentityToken` yetki gerektirmeden güvenle okunur.
    static var hasAccount: Bool { FileManager.default.ubiquityIdentityToken != nil }
}

/// Ayarlar › iCloud.
struct ICloudSettingsView: View {
    @AppStorage(ICloudSync.enabledKey) private var enabled = false
    /// Açılışta geçerli olan durum; ayar değişince "yeniden aç" notu için.
    @State private var activeAtLaunch = ICloudSync.isEnabled
    @Environment(StoreHost.self) private var host

    var body: some View {
        Form {
            if let problem = host.syncProblem {
                Section {
                    Label { Text(problem.title) } icon: { Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange) }
                    NavigationLink("Yedek al") { DataExchangeView() }
                        .accessibilityIdentifier("icloud.backup")
                    NavigationLink("Yakındaki cihazla eşitle") { NearbySyncView() }
                } footer: {
                    Text(problem.advice)
                }
            }
            Section {
                Toggle("iCloud ile eşitle", isOn: $enabled)
                    .disabled(!ICloudSync.hasAccount && !enabled)
                LabeledContent("Durum") { status }
            } footer: {
                Text("Verilerin Apple hesabındaki özel iCloud alanına şifreli gider ve diğer cihazlarınla eşitlenir. Kumbara'nın sunucusu yok; verine yalnızca sen erişirsin.")
            }
            if enabled != activeAtLaunch {
                Section {
                    Label("Değişiklik Kumbara'yı kapatıp açınca geçerli olur.", systemImage: "arrow.clockwise")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                Text("Eşitlemeyi kapatınca bu cihazdaki veri kalır; iCloud'daki kopya silinmez. Silmek için iPhone Ayarlar'ında adına dokun › iCloud › Depolamayı Yönet › Kumbara.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("iCloud")
    }

    @ViewBuilder
    private var status: some View {
        if !ICloudSync.hasAccount {
            Text("Bu cihazda iCloud hesabı yok").foregroundStyle(.orange)
        } else if host.syncProblem != nil {
            Text("Eşitlenemiyor").foregroundStyle(.orange)
        } else if activeAtLaunch {
            if let last = host.health.lastSuccess {
                HStack(spacing: 4) {
                    Text("Son eşitleme")
                    RelativeTimeText(date: last)
                }
            } else {
                Text("Açık · arka planda eşitlenir")
            }
        } else {
            Text("Kapalı · yalnız bu cihazda")
        }
    }
}

extension SyncProblem {
    var title: LocalizedStringResource {
        switch self {
        case .storageFull: "iCloud dolu, kayıtların gitmiyor"
        case .noAccount: "iCloud hesabı kapalı, kayıtların gitmiyor"
        case .stopped: "Kayıtların iCloud'a gitmiyor"
        }
    }

    var advice: LocalizedStringResource {
        switch self {
        case .storageFull: "Kayıtların bu cihazda duruyor. iCloud'da yer açtıktan sonra Kumbara'yı kapatıp aç; eşitleme sürer. Beklemeden başka cihaza geçmek için yedek al."
        case .noAccount: "Kayıtların bu cihazda duruyor. Cihazın ayarlarından Apple hesabına giriş yap, sonra Kumbara'yı kapatıp aç."
        case .stopped: "Kayıtların bu cihazda duruyor. İnternet bağlantını denetle ve Kumbara'yı kapatıp aç. Düzelmezse yedek al."
        }
    }
}

/// Özet'in başındaki eşitleme uyarısı (specs/09 §1.4). Kapatılınca aynı sorun için yeniden çıkmaz; Ayarlar'da durur.
struct SyncProblemRow: View {
    let problem: SyncProblem
    let close: () -> Void
    @State private var showsDetails = false

    var body: some View {
        HStack(spacing: 12) {
            Button { showsDetails = true } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(problem.title)
                        Text("Ne yapabilirim?").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } icon: {
                    Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
                }
                .contentShape(.rect)
            }
            .accessibilityIdentifier("summary.syncProblem")
            Button("Kapat", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showsDetails) {
            SoftEdgeStack {
                ICloudSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Kapat") { showsDetails = false }
                        }
                    }
            }
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 460)
            #endif
        }
    }
}
