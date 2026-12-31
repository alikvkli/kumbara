#if os(macOS)
import SwiftUI

/// macOS kök pencere: kenar çubuğu · içerik · denetçi (specs/06 §7).
struct RootSplitView: View {
    @Environment(AppRouter.self) private var router
    @Environment(CaptureSession.self) private var capture
    @State private var columns = NavigationSplitViewVisibility.automatic

    var body: some View {
        @Bindable var router = router

        NavigationSplitView(columnVisibility: $columns) {
            List(selection: Binding<AppRouter.Destination?>(
                get: { router.destination },
                set: { if let value = $0 { router.go(to: value) } }
            )) {
                Section {
                    ForEach(AppSection.allCases) { section in
                        Label(section.title, systemImage: section.systemImage)
                            .tag(AppRouter.Destination.section(section))
                    }
                }
                Section("Yakalama") {
                    Label("Gelen fişler", systemImage: "tray")
                        .tag(AppRouter.Destination.inbox)
                }
                Section("Uygulama") {
                    Label("Ayarlar", systemImage: "gearshape")
                        .tag(AppRouter.Destination.settings)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            NavigationStack {
                detail
                    .navigationDestination(item: router.binding(\.page)) { $0.view.id($0) }
            }
            // Bölüm ya da menüden sayfa seçilince önceki açık alt sayfalar kapanır.
            .id(router.navigationID)
            // Yalnız bölümün kök ekranında: alt sayfaların kendi "+" düğmesi var, iki "+" yan yana gelmesin.
            .toolbar { actions }
            .inspector(isPresented: $router.showsInspector) {
                Group {
                    if let id = router.selectedTransactionID {
                        TransactionInspector(id: id)
                    } else {
                        ContentUnavailableView("Seçim yok", systemImage: "sidebar.right",
                                               description: Text("Ayrıntısını görmek için bir kayıt seç."))
                    }
                }
                .inspectorColumnWidth(min: 260, ideal: 300)
            }
        }
        .id(router.splitID)
        .sheet(isPresented: $router.isPresentingQuickAdd, onDismiss: { router.presentPendingSavingsSplit() }) {
            TransactionEditor(mode: .create(.expense))
                .frame(minWidth: 460, minHeight: 480)
        }
        .sheet(item: $router.savingsSplit) { request in
            SavingsSplitSheet(income: request.income)
                .frame(minWidth: 440, minHeight: 440)
        }
        .sheet(isPresented: $router.isPresentingTradeEditor) {
            TradeEditor(mode: .create(nil))
        }
        .sheet(isPresented: $router.isPresentingMarket) {
            MarketView()
                .frame(minWidth: 520, minHeight: 560)
        }
        .frame(minWidth: 820, minHeight: 520)
        .glassWindow()
    }

    /// Her iş kendi cam kapsülünde; vurgulu cam yalnız ana eylemde (specs/06 §3).
    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Fiş içe aktar", systemImage: "doc.viewfinder") { capture.requestedSource = .files }
                .help("Fiş içe aktar")
            Button("Piyasa", systemImage: "chart.bar.xaxis") { router.isPresentingMarket = true }
                .help("Piyasa fiyatları")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Button("Ayrıntılar", systemImage: "sidebar.right") { router.showsInspector.toggle() }
                .help("Ayrıntılar")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Group {
                if router.destination == .section(.portfolio) {
                    Button("Alım/satım ekle", systemImage: "plus") { router.isPresentingTradeEditor = true }
                        .help("Alım/satım ekle")
                } else {
                    Button("Yeni işlem", systemImage: "plus") { router.isPresentingQuickAdd = true }
                        .help("Yeni işlem")
                }
            }
            .primaryActionStyle()
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch router.destination {
        case .section(let section):
            section.rootView
        case .inbox:
            ContentUnavailableView {
                Label("Fiş bırak", systemImage: "tray.and.arrow.down")
            } description: {
                Text("Fiş fotoğrafını, banka ekran görüntüsünü veya e-arşiv PDF'ini bu pencereye sürükle. Okuma tamamen bu Mac'te yapılır.")
            } actions: {
                Button("Dosya seç…") { capture.requestedSource = .files }
            }
            .navigationTitle("Gelen fişler")
        case .settings:
            SettingsView()
                .scrollContentBackground(.hidden)
        case .search:
            SearchView()
        }
    }
}
#endif
