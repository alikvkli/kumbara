import KumbaraData
import SwiftData
import SwiftUI

/// Ayarlar › Yakındaki cihazla eşitle (specs/09 §3.3): iCloud'suz, internetsiz, iki cihaz yan yanayken.
struct NearbySyncView: View {
    @Environment(\.modelContext) private var context
    @State private var finder: NearbyFinder?

    var body: some View {
        Form {
            if let finder {
                if let session = finder.session {
                    NearbySessionSections(session: session) { finder.dismissSession() }
                } else {
                    peerSections(finder)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Yakındaki cihazla eşitle")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            let finder = finder ?? NearbyFinder(context: context, baselineFile: Self.baselineFile) { backup in
                // UI testi ve örnek veri kullanıcının Yedekler klasörüne yazmaz.
                if Self.baselineFile != nil { try DataExchangeView.saveSafetyBackup(backup) }
            }
            self.finder = finder
            finder.start()
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = true
            #endif
        }
        .onDisappear {
            finder?.stop()
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
    }

    /// UI testleri ve örnek veri gerçek eşitleme geçmişine karışmaz.
    private static var baselineFile: URL? {
        ProcessInfo.processInfo.arguments.contains("-ui-testing") ? nil : NearbyBaselines.standardFile
    }

    @ViewBuilder
    private func peerSections(_ finder: NearbyFinder) -> some View {
        Section {
            if finder.isDenied {
                Label("Yerel ağ izni kapalı", systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
            } else if finder.peers.isEmpty {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Cihaz aranıyor…").foregroundStyle(.secondary)
                }
            }
            ForEach(finder.peers) { peer in
                Button { finder.connect(to: peer) } label: {
                    Label { Text(verbatim: peer.name).foregroundStyle(Color.primary) } icon: { Image(systemName: "laptopcomputer.and.iphone") }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                #if os(macOS)
                .buttonStyle(.plain)
                #endif
                .accessibilityIdentifier("nearby.peer")
            }
        } header: {
            Text("Yakındaki cihazlar")
        } footer: {
            if finder.isDenied {
                Text("Cihazın ayarlarında Gizlilik ve Güvenlik › Yerel Ağ bölümünden Kumbara'ya izin ver, sonra bu ekranı yeniden aç.")
            } else {
                Text("Öteki cihazda da Kumbara'da bu ekranı aç. Wi-Fi ve Bluetooth açık olsun; internet gerekmez.")
            }
        }
        Section {
            Text("Eklediğin, düzelttiğin ve sildiğin kayıtlar iki yöne geçer. Aynı işlem iki cihazda da değiştiyse son düzenlenen kalır.")
            Text("Kayıtların şifreli gider ve yalnız iki cihazın arasında kalır.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

private struct NearbySessionSections: View {
    let session: NearbySession
    let close: () -> Void

    var body: some View {
        switch session.state {
        case .connecting:
            Section { progress("Bağlanıyor…") }
            cancel
        case .confirm(let code):
            Section {
                codeText(code)
            } footer: {
                Text("\(session.peerName) ekranında da aynı kod varsa onayla. Farklıysa vazgeç.")
            }
            Section {
                Button("Kodlar aynı, eşitle") { session.confirm() }.accessibilityIdentifier("nearby.confirm")
                Button("Vazgeç", role: .cancel) { session.cancel() }
            }
        case .waitingForPeer(let code):
            Section {
                codeText(code)
                progress("Öteki cihazda onay bekleniyor…")
            }
            cancel
        case .syncing:
            // Kayıtlar yazılırken vazgeçme sunulmaz.
            Section { progress("Eşitleniyor…") } footer: { Text("İki cihazda da bu ekranı açık tut.") }
        case .finished(let summary):
            Section {
                Label("Eşitlendi", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityIdentifier("nearby.finished")
                LabeledContent("Bu cihaza gelen") { changes(summary.received) }
                LabeledContent("Öteki cihaza giden") { changes(summary.sent) }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if !summary.isComplete {
                        Text("Kayıtlar aktarıldı ama iki cihazın birebir aynı olduğu doğrulanamadı. Bir kez daha eşitle.").foregroundStyle(.orange)
                    }
                    if !summary.received.isEmpty {
                        #if os(iOS)
                        Text("Bu cihazın önceki hâli Dosyalar › Kumbara › Yedekler klasöründe.")
                        #else
                        Text("Bu cihazın önceki hâli Kumbara'nın Belgeler › Yedekler klasöründe.")
                        #endif
                    }
                }
            }
            Section { Button("Tamam", action: close) }
        case .failed(let error):
            Section {
                Label(error.title, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } footer: {
                Text(error.advice)
            }
            Section { Button("Cihazlara dön", action: close) }
        }
    }

    private var cancel: some View { Section { Button("Vazgeç", role: .cancel) { session.cancel() } } }

    private func progress(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(title)
        }
    }

    private func codeText(_ code: String) -> some View {
        Text(verbatim: "\(code.prefix(3)) \(code.suffix(3))")
            .font(.system(.largeTitle, design: .rounded).weight(.semibold))
            .monospacedDigit()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
            .accessibilityIdentifier("nearby.code")
    }

    private func changes(_ value: NearbyChanges) -> Text {
        guard !value.isEmpty else { return Text("Değişiklik yok") }
        var parts: [String] = []
        if value.added > 0 { parts.append(String(localized: "\(value.added) yeni")) }
        if value.edited > 0 { parts.append(String(localized: "\(value.edited) düzeltme")) }
        if value.deleted > 0 { parts.append(String(localized: "\(value.deleted) silme")) }
        return Text(verbatim: parts.joined(separator: ", "))
    }
}

private extension NearbyError {
    var title: LocalizedStringKey {
        switch self {
        case .versionMismatch: "Kumbara sürümleri farklı"
        case .declined: "Eşitleme iptal edildi"
        case .changedMeanwhile: "Bu sırada bir kayıt değişti"
        case .protocolMismatch, .disconnected: "Bağlantı koptu"
        }
    }

    var advice: LocalizedStringKey {
        switch self {
        case .versionMismatch: "İki cihazda da Kumbara'yı güncelle, sonra yeniden dene."
        case .declined: "Hiçbir kayıt değişmedi."
        case .changedMeanwhile: "Hiçbir kayıt değişmedi. Yeniden dene."
        case .protocolMismatch, .disconnected: "Cihazları yaklaştır ve iki cihazda da bu ekranı açık tutup yeniden dene. Yarım kalan eşitleme kayıt kaybettirmez."
        }
    }
}
