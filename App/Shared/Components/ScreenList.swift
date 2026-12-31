import SwiftUI

/// İçerik ekranlarının listesi (specs/06 §7). iOS'ta sistem listesi; macOS'ta cam pencerenin üstünde duran yuvarlak
/// gruplar: `List` orada düz beyaz zemin ve tam genişlikte çizgiler çiziyordu.
struct ScreenList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        Form { content }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        #else
        List { content }
        #endif
    }
}

extension View {
    /// Satır eylemleri: iOS'ta kaydırma, macOS'ta sağ tık menüsü (gruplu formda kaydırma yoktur).
    func rowActions<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
        #if os(macOS)
        contextMenu(menuItems: actions)
        #else
        swipeActions(content: actions)
        #endif
    }

    /// Satırın tamamı düğme: metin vurgu renginde görünmez, macOS'ta düğme çerçevesi çizilmez.
    func rowButtonStyle() -> some View {
        #if os(macOS)
        buttonStyle(.plain)
        #else
        tint(.primary)
        #endif
    }

    /// Satır içindeki ikincil düğme (Onayla, Ekle): macOS'ta cam, iOS'ta sistem kapsülü (specs/06 §6.4).
    func secondaryActionStyle() -> some View {
        #if os(macOS)
        buttonStyle(.glass)
        #else
        buttonStyle(.bordered)
        #endif
    }

    /// macOS pencerelerinin cam zemini; saydamlığı ve *Şeffaflığı Azalt*'ı sistem yönetir (specs/06 §1).
    func glassWindow() -> some View {
        #if os(macOS)
        scrollContentBackground(.hidden)
        .containerBackground(for: .window) {
            // Masaüstünün rengi süzülür; sistem zemini üstüne binerek rakamların karşıtlığını korur.
            Rectangle().fill(.regularMaterial).overlay(.background.opacity(0.5))
        }
        #else
        self
        #endif
    }
}
