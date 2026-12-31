import KumbaraCore
import KumbaraData
import SwiftData
import SwiftUI

/// Kategoriler (REQ-L5): iki seviyeli; yeniden adlandırma, ekleme, arşivleme.
/// Kullanılmış kategori silinmez, arşivlenir (geçmiş kayıtlar bozulmasın).
struct CategoriesView: View {
    @Query(sort: \LedgerCategory.sortIndex) private var all: [LedgerCategory]
    @State private var kind = CategoryKind.expense
    @State private var editing: CategoryEditor.Target?

    private var tops: [LedgerCategory] {
        all.filter { $0.parent == nil && $0.kind == kind && $0.mergedIntoID == nil }
    }

    var body: some View {
        ScreenList {
            Section {
                Picker("Tür", selection: $kind) {
                    ForEach(CategoryKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .listRowBackground(Color.clear)
            }
            ForEach(tops) { top in
                Section {
                    row(top)
                    ForEach((top.children ?? []).filter { $0.mergedIntoID == nil }.sorted { $0.sortIndex < $1.sortIndex }) { child in
                        row(child).padding(.leading, 28)
                    }
                    Button("Alt kategori ekle", systemImage: "plus") { editing = .new(kind: kind, parent: top) }
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("Kategoriler")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Kategori ekle", systemImage: "plus") { editing = .new(kind: kind, parent: nil) }
            }
        }
        .sheet(item: $editing) { target in
            CategoryEditor(target: target, nextSortIndex: (all.map(\.sortIndex).max() ?? 0) + 1)
        }
    }

    private func row(_ category: LedgerCategory) -> some View {
        Button {
            editing = .existing(category)
        } label: {
            HStack {
                CategoryBadge(systemImage: category.resolvedSymbol, color: category.color.color)
                Text(verbatim: category.name)
                    .foregroundStyle(category.isArchived ? .secondary : .primary)
                Spacer()
                if category.isArchived {
                    Text("Arşivde").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .rowButtonStyle()
    }
}

struct CategoryEditor: View {
    enum Target: Identifiable {
        case new(kind: CategoryKind, parent: LedgerCategory?)
        case existing(LedgerCategory)

        var id: String {
            switch self {
            case .new(let kind, let parent): "new-\(kind.rawValue)-\(parent?.id.uuidString ?? "top")"
            case .existing(let category): category.id.uuidString
            }
        }
    }

    let target: Target
    let nextSortIndex: Int

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = CategoryColor.gray
    /// Boş: alt kategoride üst kategorininki kullanılır.
    @State private var symbol = ""
    @State private var isArchived = false
    @State private var didLoad = false

    private var existing: LedgerCategory? {
        if case .existing(let category) = target { return category }
        return nil
    }

    private var isValid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        SoftEdgeStack {
            Form {
                Section {
                    TextField("Ad", text: $name)
                    NavigationLink {
                        CategorySymbolPicker(selection: $symbol, color: badgeColor, inheritedSymbol: parentSymbol)
                    } label: {
                        LabeledContent("Sembol") {
                            CategoryBadge(systemImage: displayedSymbol, color: badgeColor)
                        }
                    }
                    .accessibilityIdentifier("category.symbol")
                    if existing?.parent == nil, !isNewChild {
                        Picker("Renk", selection: $color) {
                            ForEach(CategoryColor.allCases, id: \.self) { color in
                                Label {
                                    Text(color.label)
                                } icon: {
                                    Image(systemName: "circle.fill").foregroundStyle(color.color)
                                }
                                .tag(color)
                            }
                        }
                    }
                }
                if existing != nil {
                    Section {
                        Toggle("Arşivle", isOn: $isArchived)
                    } footer: {
                        Text("Arşivlenen kategori yeni işlemlerde görünmez; geçmiş kayıtlar korunur.")
                    }
                }
            }
            .formStyle(.grouped)
            .keyboardDone()
            .navigationTitle(existing == nil ? "Yeni kategori" : "Kategoriyi düzenle")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet", action: save)
                        .primaryActionStyle()
                        .disabled(!isValid)
                }
            }
            .task {
                guard !didLoad else { return }
                didLoad = true
                if let existing {
                    name = existing.name
                    color = existing.color
                    symbol = existing.symbol
                    isArchived = existing.isArchived
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 320)
        #endif
    }

    /// Alt kategorinin üstü (yeni ya da mevcut); üst kategoride `nil`.
    private var parent: LedgerCategory? {
        switch target {
        case .new(_, let parent): parent
        case .existing(let category): category.parent
        }
    }

    private var parentSymbol: String? { parent?.resolvedSymbol }
    private var badgeColor: Color { (parent?.color ?? color).color }
    private var displayedSymbol: String { symbol.isEmpty ? (parentSymbol ?? "circle") : symbol }

    private var isNewChild: Bool {
        if case .new(_, let parent) = target { return parent != nil }
        return false
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        switch target {
        case .existing(let category):
            category.name = trimmed
            category.isArchived = isArchived
            // Üst kategoride boş sembol "circle"a düşer; açıkça saklanır.
            category.symbol = category.parent == nil && symbol.isEmpty ? "circle" : symbol
            if category.parent == nil { category.color = color }
        case .new(let kind, let parent):
            context.insert(LedgerCategory(name: trimmed, kind: kind,
                                          symbol: parent == nil && symbol.isEmpty ? "circle" : symbol,
                                          color: parent?.color ?? color,
                                          parent: parent, sortIndex: nextSortIndex))
        }
        try? context.save()
        dismiss()
    }
}

/// Kategori sembolü seçimi: gruplu ızgara, kategorinin rengiyle. Alt kategoride ilk seçenek
/// "Üst kategoriyle aynı" (boş sembol).
struct CategorySymbolPicker: View {
    @Binding var selection: String
    let color: Color
    let inheritedSymbol: String?
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 52), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let inheritedSymbol {
                    Button {
                        choose("")
                    } label: {
                        HStack(spacing: 12) {
                            CategoryBadge(systemImage: inheritedSymbol, color: color)
                            Text("Üst kategoriyle aynı")
                            Spacer()
                            if selection.isEmpty { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(CategorySymbols.groups, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(LocalizedStringKey(group.title))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(group.symbols.filter(Self.exists), id: \.self) { name in
                                cell(name)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Sembol")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func cell(_ name: String) -> some View {
        let isSelected = selection == name
        return Button {
            choose(name)
        } label: {
            Image(systemName: name)
                .font(.title3)
                .foregroundStyle(isSelected ? .white : color)
                .frame(width: 52, height: 52)
                .background(isSelected ? color : color.opacity(0.12), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func choose(_ name: String) {
        selection = name
        dismiss()
    }

    /// Eski sistemlerde olmayan bir ad boş daire çizmesin.
    private static func exists(_ name: String) -> Bool {
        #if os(iOS)
        UIImage(systemName: name) != nil
        #else
        NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        #endif
    }
}
