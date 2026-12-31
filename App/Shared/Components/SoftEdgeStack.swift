import SwiftUI

/// Uygulamanın gezinme yığını. iOS 27'nin varsayılanı, kaydırınca başlığın altına düz beyaz bir zemin çiziyor;
/// burada içerik başlığın altında yumuşakça silinir (specs/06 §6.3). Ayar sayfalara (sheet) dışarıdan
/// geçmediği için sekmeler de sayfalar da `NavigationStack` yerine bunu kullanır.
struct SoftEdgeStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack { content }
            #if os(iOS)
            .scrollEdgeEffectStyle(.soft, for: .top)
            #endif
    }
}
