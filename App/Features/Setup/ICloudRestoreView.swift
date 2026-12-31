import SwiftUI

/// Başlarken › "iCloud'dan devam et": eşitleme açılırken ve kayıtlar inerken durum (specs/06 §10).
struct ICloudRestoreView: View {
    let setUpAsNew: () -> Void
    let finish: () -> Void
    @Environment(StoreHost.self) private var host

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("iCloud")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
    }

    @ViewBuilder
    private var content: some View {
        switch host.restore {
        case .idle, .connecting, .found:
            ProgressView("iCloud'a bağlanılıyor")
        case .importing:
            ContentUnavailableView {
                ProgressView()
                Text("Kayıtların iniyor")
            } description: {
                Text("Birkaç dakika sürebilir. Beklemezsen arka planda iner.")
            } actions: {
                Button("Arka planda insin", action: finish)
            }
        case .empty(let isSyncing):
            ContentUnavailableView {
                Label("iCloud'da kayıt bulunamadı", systemImage: "icloud")
            } description: {
                if isSyncing {
                    Text("Öteki cihazında Ayarlar › iCloud › \"iCloud ile eşitle\" açık olmalı. Eşitleme bu cihazda açık kalır; kayıtların gelince burada görünür.")
                } else {
                    Text("Öteki cihazında Ayarlar › iCloud › \"iCloud ile eşitle\" seçeneğini aç, Kumbara'yı kapatıp aç ve yeniden dene.")
                }
            } actions: {
                Button("Yeni kurulum yap", action: setUpAsNew)
                    .accessibilityIdentifier("setup.new")
                if isSyncing {
                    Button("Öteki cihazda açacağım", action: finish)
                } else {
                    Button("Yeniden dene", action: retry)
                }
            }
        case .noAccount:
            ContentUnavailableView {
                Label("iCloud kullanılamıyor", systemImage: "icloud.slash")
            } description: {
                Text("Cihazın ayarlarından Apple hesabına giriş yap ve Kumbara için iCloud'un açık olduğunu denetle.")
            } actions: {
                Button("Yeniden dene", action: retry)
                Button("Yeni kurulum yap", action: setUpAsNew)
            }
        case .failed(let detail, let isSyncing):
            ContentUnavailableView {
                Label("Kayıtların alınamadı", systemImage: "exclamationmark.icloud")
            } description: {
                if isSyncing {
                    Text("Eşitleme açık; bağlantı kurulunca kendiliğinden yeniden denenir.")
                }
                Text(verbatim: detail)
            } actions: {
                if isSyncing {
                    Button("Arka planda insin", action: finish)
                } else {
                    Button("Yeniden dene", action: retry)
                }
                Button("Yeni kurulum yap", action: setUpAsNew)
            }
        }
    }

    private func retry() { Task { await host.restoreFromICloud() } }
}
