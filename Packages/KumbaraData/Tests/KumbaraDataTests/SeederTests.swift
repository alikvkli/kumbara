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

    @Test("Yalnız tohum verisi kullanıcı kaydı sayılmaz")
    func seedsAreNotUserRecords() throws {
        let context = try containers.make()
        try LedgerSeeder.seedIfNeeded(context, locale: Locale(identifier: "tr_TR"))
        #expect(try !LedgerSeeder.hasUserRecords(context))
    }

    @Test("Eklenen hesap ya da işlem kullanıcı kaydıdır")
    func additionsAreUserRecords() throws {
        let locale = Locale(identifier: "tr_TR")
        let added = try containers.make()
        try LedgerSeeder.seedIfNeeded(added, locale: locale)
        added.insert(LedgerAccount(name: "Banka", kind: .bank, currency: .TRY))
        try added.save()
        #expect(try LedgerSeeder.hasUserRecords(added))

        let spent = try containers.make()
        try LedgerSeeder.seedIfNeeded(spent, locale: locale)
        spent.insert(LedgerTransaction(date: .now, amount: Money(59, .TRY), kind: .expense))
        try spent.save()
        #expect(try LedgerSeeder.hasUserRecords(spent))
    }
}
