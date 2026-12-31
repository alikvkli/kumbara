#if os(iOS)
import KumbaraCore
import SwiftUI

/// iOS / iPadOS kök gezinme (specs/06 §6.1).
/// Sekme gezinme içindir; "+" sekmesi yoktur, ekleme araç çubuğundadır (§6.2).
struct RootTabView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router

        TabView(selection: $router.destination) {
            ForEach(AppSection.allCases) { section in
                Tab(section.title, systemImage: section.systemImage, value: AppRouter.Destination.section(section)) {
                    NavigationStack {
                        section.rootView
                            .modifier(QuickActionsToolbar(section: section))
                    }
                }
            }

            // Başlık açıkça verilir: VoiceOver ve UI testleri sekmeyi "Ara" adıyla bulur.
            Tab("Ara", systemImage: "magnifyingglass", value: AppRouter.Destination.search, role: .search) {
                NavigationStack { SearchView() }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tabBarMinimizeBehavior(.onScrollDown)
        .sheet(isPresented: $router.isPresentingMarket) {
            MarketView()
        }
    }
}

/// Her sekmenin araç çubuğundaki ekleme + fiş tarama grubu; sayfa butondan morph eder
/// (specs/06 §5, §6.2).
struct QuickActionsToolbar: ViewModifier {
    let section: AppSection
    @Environment(AppRouter.self) private var router
    @Namespace private var transition
    @State private var showsSettings = false

    /// Ziyaret edilmiş sekmeler hiyerarşide kalır; sayfayı yalnız etkin sekme sunar.
    private var isPresentingQuickAdd: Binding<Bool> {
        Binding(
            get: { router.isPresentingQuickAdd && router.destination == .section(section) },
            set: { if router.isPresentingQuickAdd != $0 { router.isPresentingQuickAdd = $0 } }
        )
    }

    private var savingsSplit: Binding<SavingsSplitRequest?> {
        Binding(
            get: { router.destination == .section(section) ? router.savingsSplit : nil },
            set: { router.savingsSplit = $0 }
        )
    }

    private var isPresentingTradeEditor: Binding<Bool> {
        Binding(
            get: { router.isPresentingTradeEditor && router.destination == .section(section) },
            set: { if router.isPresentingTradeEditor != $0 { router.isPresentingTradeEditor = $0 } }
        )
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Ayarlar", systemImage: "gearshape") { showsSettings = true }
                }
                ToolbarItem(placement: .primaryAction) {
                    CaptureMenu()
                }
                ToolbarItem(placement: .primaryAction) {
                    if section == .portfolio {
                        Button("Alım/satım ekle", systemImage: "plus") { router.isPresentingTradeEditor = true }
                    } else {
                        Button("Yeni işlem", systemImage: "plus") { router.isPresentingQuickAdd = true }
                    }
                }
                .matchedTransitionSource(id: "quick-add", in: transition)
            }
            .sheet(isPresented: isPresentingQuickAdd, onDismiss: { router.presentPendingSavingsSplit() }) {
                TransactionEditor(mode: .create(.expense))
                    .presentationDetents([.medium, .large])
                    .navigationTransition(.zoom(sourceID: "quick-add", in: transition))
            }
            .sheet(isPresented: isPresentingTradeEditor) {
                TradeEditor(mode: .create(nil))
                    .navigationTransition(.zoom(sourceID: "quick-add", in: transition))
            }
            .sheet(item: savingsSplit) { request in
                SavingsSplitSheet(income: request.income)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showsSettings) {
                NavigationStack { SettingsView() }
            }
    }
}
#endif
