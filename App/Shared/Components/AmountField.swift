import Combine
import KumbaraCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Tutar alanı: yazarken binlikleri ayırır (41114 → 41.114) ve imleci yerinde tutar (specs/06 §6.2).
/// `TextField` yerine geçer; klavye türü, yazı tipi ve odak dışarıdan verilir.
struct AmountField: View {
    private let title: LocalizedStringKey
    @Binding private var text: String
    private let prompt: Text?
    @Environment(\.locale) private var locale
    #if os(iOS)
    @FocusState private var isFocused: Bool
    @State private var last = LastText()
    #else
    @State private var selection: TextSelection?
    #endif

    init(_ title: LocalizedStringKey, text: Binding<String>, prompt: Text? = nil) {
        self.title = title
        _text = text
        self.prompt = prompt
    }

    #if os(iOS)
    // Biçimleme tuş vuruşuyla aynı anda, UITextField'da yapılır. `onChange` bir sonraki görünüm turunda
    // çalıştığından hızlı yazımda arada gelen rakamları siliyordu (TradeUITests).
    var body: some View {
        TextField(title, text: $text, prompt: prompt)
            .focused($isFocused)
            .onChange(of: text, initial: true) { _, new in last.value = new }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { note in
                guard isFocused, let field = note.object as? UITextField, field.isFirstResponder else { return }
                format(field)
            }
    }

    private func format(_ field: UITextField) {
        let new = field.text ?? ""
        let edited = AmountInput(locale: locale).edit(from: last.value, to: new)
        last.value = edited.text
        guard edited.text != new else { return }
        field.text = edited.text
        let offset = edited.text.prefix(edited.caret).utf16.count
        if let position = field.position(from: field.beginningOfDocument, offset: offset) {
            field.selectedTextRange = field.textRange(from: position, to: position)
        }
        field.sendActions(for: .editingChanged)
    }

    /// Alanın son metni; görünümü yeniden çizdirmemek için gözlenmeyen sınıf.
    private final class LastText { var value = "" }
    #else
    var body: some View {
        TextField(title, text: $text, selection: $selection, prompt: prompt)
            .onChange(of: text) { old, new in
                let edited = AmountInput(locale: locale).edit(from: old, to: new)
                guard edited.text != new else { return }
                text = edited.text
                selection = TextSelection(insertionPoint: edited.text.index(edited.text.startIndex, offsetBy: edited.caret))
            }
    }
    #endif
}

extension View {
    /// Klavyenin üstünde "Bitti". Metin alanı olan her forma eklenir; rakam klavyesinin kapatma tuşu yoktur.
    @ViewBuilder
    func keyboardDone() -> some View {
        #if os(iOS)
        modifier(KeyboardDoneBar())
        #else
        self
        #endif
    }
}

#if os(iOS)
/// `ToolbarItem(placement: .keyboard)` kullanılmaz: alan sayfa açılırken odaklanınca ve yarım sayfada hiç
/// çizilmiyor (TradeUITests). Bunun yerine bir alan düzenlenirken alt güvenli alanda durur.
private struct KeyboardDoneBar: ViewModifier {
    @State private var isEditing = false

    private func events(_ names: Notification.Name...) -> Publishers.MergeMany<NotificationCenter.Publisher> {
        Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
    }

    func body(content: Content) -> some View {
        content
            .safeAreaBar(edge: .bottom) {
                if isEditing {
                    KeyboardDoneButton()
                        .buttonStyle(.glass)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
            }
            // Çok satırlı alan (Not) UITextView'dur.
            .onReceive(events(UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification)) { _ in
                isEditing = true
            }
            .onReceive(events(UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification)) { _ in
                isEditing = false
            }
    }
}

struct KeyboardDoneButton: View {
    var body: some View {
        Button("Bitti") {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .fontWeight(.semibold)
        .accessibilityIdentifier("keyboard.done")
    }
}
#endif
