import Foundation
import KumbaraCore
import SwiftData
import Testing
@testable import KumbaraData

@Suite("Varsayılan kategori ikonları")
@MainActor
struct SeederTests {
    private let containers = ContainerBag()

    private func category(_ key: String, in context: ModelContext) throws -> LedgerCategory {
        try #require(try context.fetch(FetchDescriptor<LedgerCategory>()).first { $0.seedKey == key })
    }

    @Test("Eski varsayılan ikon yenisiyle değişir, kullanıcının seçtiği ikona dokunulmaz")
    func updatesOnlyUntouchedSymbols() throws {
        let context = try containers.make()
        let locale = Locale(identifier: "tr_TR")
        try LedgerSeeder.seedIfNeeded(context, locale: locale)
        // Eski sürümden gelen depo: alt kategori mirastaydı (""), Eğitim "book"; kullanıcı Abonelikler'i değiştirmiş.
        try category("market.food", in: context).symbol = ""
        try category("education", in: context).symbol = "book"
        try category("subscriptions", in: context).symbol = "star"
        try context.save()

        try LedgerSeeder.seedIfNeeded(context, locale: locale)

        #expect(try category("market.food", in: context).symbol == "carrot")
        #expect(try category("education", in: context).symbol == "graduationcap")
        #expect(try category("subscriptions", in: context).symbol == "star")
    }
}
