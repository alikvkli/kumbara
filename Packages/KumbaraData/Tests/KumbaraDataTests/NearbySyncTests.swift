import Foundation
import KumbaraCore
import Network
import SwiftData
import Testing
@testable import KumbaraData

/// Bellekteki iki uçlu bağlantı; `tamper` iletileri yolda değiştirir.
private final class Pipe: NearbyChannel {
    let incoming: AsyncStream<Data>, outgoing: AsyncStream<Data>.Continuation, own: AsyncStream<Data>.Continuation
    let tamper: @Sendable (Data) -> Data
    let box: Box
    actor Box {
        var iterator: AsyncStream<Data>.AsyncIterator
        init(_ stream: AsyncStream<Data>) { iterator = stream.makeAsyncIterator() }
        func next() async -> Data? {
            var copy = iterator
            defer { iterator = copy }
            return await copy.next(isolation: self)
        }
    }
    init(_ incoming: (AsyncStream<Data>, AsyncStream<Data>.Continuation), _ outgoing: AsyncStream<Data>.Continuation,
         tamper: @escaping @Sendable (Data) -> Data) {
        self.incoming = incoming.0
        own = incoming.1
        self.outgoing = outgoing
        self.tamper = tamper
        box = Box(incoming.0)
    }
    static func pair(tamper: @escaping @Sendable (Data) -> Data = { $0 }) -> (Pipe, Pipe) {
        let a = AsyncStream<Data>.makeStream(), b = AsyncStream<Data>.makeStream()
        return (Pipe((a.stream, a.continuation), b.continuation, tamper: tamper), Pipe((b.stream, b.continuation), a.continuation, tamper: { $0 }))
    }
    func send(_ data: Data) async throws {
        if case .terminated = outgoing.yield(tamper(data)) { throw NearbyError.disconnected }
    }
    func receive() async throws -> Data {
        guard let data = await box.next() else { throw NearbyError.disconnected }
        return data
    }
    func close() { outgoing.finish(); own.finish() }
}

@MainActor
@Suite("Yakındaki cihazla eşitleme (specs/09 §3.3)")
struct NearbySyncTests {
    private let containers = ContainerBag()
    private let turkish = Locale(identifier: "tr_TR")
    private let now = Date(timeIntervalSince1970: 1_798_700_000)

    /// Bir cihaz: deposu ve eşitleme geçmişi.
    @MainActor private final class Device {
        let context: ModelContext
        let file = FileManager.default.temporaryDirectory.appending(path: "yakin-\(UUID().uuidString).json")
        var backups = 0
        init(_ context: ModelContext) { self.context = context }
        var ledger: LedgerStore { LedgerStore(context: context) }
        func all<T: PersistentModel>(_: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        func merchants() throws -> [String] { try all(LedgerTransaction.self).compactMap(\.merchant).sorted() }
        func session(_ channel: any NearbyChannel, isInitiator: Bool) -> NearbySession {
            NearbySession(channel: channel, context: context, isInitiator: isInitiator, name: isInitiator ? "Mac" : "iPhone",
                          baselines: NearbyBaselines(file: file)) { _ in self.backups += 1 }
        }
    }

    private func device(seededAt offset: TimeInterval = 0) throws -> Device {
        let context = try containers.make()
        try LedgerSeeder.seedIfNeeded(context, locale: turkish, now: now + offset)
        return Device(context)
    }

    @discardableResult
    private func add(_ merchant: String, _ amount: Decimal, to device: Device, category: String = "market") throws -> LedgerTransaction {
        let cash = try #require(try device.all(LedgerAccount.self).first { $0.kind == .cash && $0.mergedIntoID == nil })
        let category = try #require(try device.ledger.category(seedKey: category))
        return try device.ledger.save(TransactionDraft(amount: amount, date: now, account: cash.ref, category: category.ref, merchant: merchant), now: now)
    }

    private func edit(_ transaction: LedgerTransaction, _ amount: Decimal, at offset: TimeInterval, on device: Device) throws {
        var draft = transaction.draft
        draft.amount = amount
        try device.ledger.save(draft, editing: transaction, now: now + offset)
    }

    private func wait(_ session: NearbySession, until condition: (NearbySession.State) -> Bool) async throws {
        for _ in 0..<2_000 where !condition(session.state) { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition(session.state), "\(session.state)")
    }

    private func isConfirm(_ state: NearbySession.State) -> Bool { if case .confirm = state { true } else { false } }

    @discardableResult
    private func sync(_ a: Device, _ b: Device) async throws -> NearbySession.Summary {
        let pipes = Pipe.pair()
        let (first, second) = (a.session(pipes.0, isInitiator: true), b.session(pipes.1, isInitiator: false))
        async let one: Void = first.run()
        async let two: Void = second.run()
        try await wait(first, until: isConfirm)
        try await wait(second, until: isConfirm)
        #expect(first.state == second.state)  // aynı kod
        first.confirm()
        second.confirm()
        _ = await (one, two)
        guard case .finished(let summary) = first.state, case .finished(let other) = second.state else {
            throw TestFailure(description: "\(first.state) / \(second.state)")
        }
        #expect(summary.isComplete && other.isComplete)
        #expect(summary.received == other.sent && summary.sent == other.received)
        let (left, right) = (try ExchangeStore(context: a.context).nearbyRecords(), try ExchangeStore(context: b.context).nearbyRecords())
        let different = Set(left.keys).union(right.keys).filter { left[$0] != right[$0] }
            .map { "\($0): \(left[$0].map(String.init(describing:)) ?? "yok") ≠ \(right[$0].map(String.init(describing:)) ?? "yok")" }
        #expect(different.isEmpty, "\(different.prefix(3))")
        return summary
    }
    private struct TestFailure: Error { var description: String }

    @Test("İlk eşitleme: iki cihazın kayıtları birleşir, varsayılan kategoriler ve Nakit çoğalmaz")
    func firstSync() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try add("Mac Market", 100, to: mac)
        try add("Telefon Market", 200, to: phone)
        let summary = try await sync(mac, phone)
        #expect(summary.received.added == 1 && summary.received.edited == 0 && summary.received.deleted == 0)
        #expect(summary.sent.added == 1 && summary.sent.edited == 0 && summary.sent.deleted == 0)
        for device in [mac, phone] {
            #expect(try device.merchants() == ["Mac Market", "Telefon Market"])
            let visible = try device.all(LedgerCategory.self).filter { $0.mergedIntoID == nil }
            #expect(Set(visible.compactMap(\.seedKey)).count == visible.count)
            #expect(try device.all(LedgerAccount.self).count { $0.mergedIntoID == nil } == 1)
            #expect(try device.all(LedgerTransaction.self).allSatisfy { $0.account?.mergedIntoID == nil && $0.category?.seedKey == "market" })
            #expect(device.backups == 1)
        }
        // Hemen ardından ikinci eşitleme hiçbir şey değiştirmez.
        let again = try await sync(phone, mac)
        #expect(again.received.isEmpty && again.sent.isEmpty)
        #expect(mac.backups == 1 && phone.backups == 1)
    }

    @Test("Ekleme, düzeltme ve silme iki yöne geçer; silinen geri gelmez")
    func addEditDelete() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try add("Düzeltilecek", 100, to: mac)
        try add("Silinecek", 200, to: mac)
        try await sync(mac, phone)

        let onPhone = try phone.all(LedgerTransaction.self)
        try edit(try #require(onPhone.first { $0.merchant == "Düzeltilecek" }), 150, at: 60, on: phone)
        try phone.ledger.delete(try #require(onPhone.first { $0.merchant == "Silinecek" }))
        try add("Yeni", 50, to: mac)
        let summary = try await sync(mac, phone)
        #expect(summary.received == changes(edited: 1, deleted: 1))
        #expect(summary.sent == changes(added: 1))
        for device in [mac, phone] {
            #expect(try device.merchants() == ["Düzeltilecek", "Yeni"])
            #expect(try device.all(LedgerTransaction.self).first { $0.merchant == "Düzeltilecek" }?.amount.amount == 150)
        }
        try await sync(phone, mac)
        #expect(try mac.merchants() == ["Düzeltilecek", "Yeni"])
    }

    private func changes(added: Int = 0, edited: Int = 0, deleted: Int = 0) -> NearbyChanges {
        var changes = NearbyChanges(from: [:], to: .init(records: [:], aliases: [:]))
        (changes.added, changes.edited, changes.deleted) = (added, edited, deleted)
        return changes
    }

    @Test("Çakışma: iki yerde düzeltilende sonuncusu; birinde silinip ötekinde düzeltilen kalır")
    func conflicts() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try add("İkisi de", 100, to: mac)
        try add("Silindi/düzeltildi", 100, to: mac)
        try await sync(mac, phone)
        func find(_ name: String, _ device: Device) throws -> LedgerTransaction {
            try #require(try device.all(LedgerTransaction.self).first { $0.merchant == name })
        }
        try edit(find("İkisi de", mac), 111, at: 100, on: mac)
        try edit(find("İkisi de", phone), 222, at: 200, on: phone)
        try mac.ledger.delete(find("Silindi/düzeltildi", mac))
        try edit(find("Silindi/düzeltildi", phone), 333, at: 100, on: phone)
        try await sync(mac, phone)
        for device in [mac, phone] {
            #expect(try find("İkisi de", device).amount.amount == 222)
            #expect(try find("Silindi/düzeltildi", device).amount.amount == 333)
        }
    }

    @Test("Silinen planlı taksit, öteki cihazda kendiliğinden kesinleşti diye geri gelmez")
    func deletedInstallmentStaysDeleted() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        let card = LedgerAccount(name: "Kart", kind: .card, currency: .TRY, sortIndex: 1)
        mac.context.insert(card)
        try mac.context.save()
        let parts = try InstallmentStore(context: mac.context)
            .save(TransactionDraft(amount: 300, date: now, account: card.ref, merchant: "Taksit"), count: 3, now: now)
        try await sync(mac, phone)
        #expect(try phone.all(LedgerTransaction.self).count == 3)
        #expect(try phone.all(LedgerTransaction.self).allSatisfy { $0.account?.name == "Kart" })

        try InstallmentStore(context: mac.context).cancelRemaining(of: try #require(parts[0].installmentPlanID))
        try InstallmentStore(context: phone.context).postDue(now: now + 40 * 86_400)
        try await sync(phone, mac)
        #expect(try phone.all(LedgerTransaction.self).count == 1)
        #expect(try mac.all(LedgerTransaction.self).count == 1)
    }

    @Test("Silinen hesaba öteki cihazda işlem eklendiyse hesap geri gelir")
    func referencedAccountComesBack() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        let bank = LedgerAccount(name: "Banka", kind: .bank, currency: .TRY, sortIndex: 1)
        mac.context.insert(bank)
        try mac.context.save()
        try await sync(mac, phone)
        mac.context.delete(bank)
        try mac.context.save()
        let onPhone = try #require(try phone.all(LedgerAccount.self).first { $0.name == "Banka" })
        try phone.ledger.save(TransactionDraft(amount: 10, date: now, account: onPhone.ref, merchant: "Havale"), now: now)
        try await sync(mac, phone)
        #expect(try mac.all(LedgerTransaction.self).first?.account?.name == "Banka")
    }

    @Test("Örnek verinin tamamı boş cihaza eksiksiz gider; her kayıt türünde silme geçer")
    func everyRecordType() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try DemoData.load(into: mac.context, now: now)
        try await sync(mac, phone)
        func counts(_ device: Device) throws -> [Int] {
            [try device.all(LedgerTransaction.self).count, try device.all(AssetTrade.self).count, try device.all(Budget.self).count,
             try device.all(RecurringRule.self).count, try device.all(DebtRecord.self).count, try device.all(Person.self).count,
             try device.all(RentContract.self).count, try device.all(Loan.self).count, try device.all(Goal.self).count,
             try device.all(SavingsPlan.self).count, try device.all(PriceSnapshot.self).count, try device.all(PriceAlert.self).count]
        }
        #expect(try counts(phone) == counts(mac))
        let month = LedgerMonth(containing: now, calendar: .current)
        #expect(try phone.ledger.summary(for: month, currency: .TRY, calendar: .current).expense
                == mac.ledger.summary(for: month, currency: .TRY, calendar: .current).expense)
        for item in try phone.all(LedgerTransaction.self) { phone.context.delete(item) }
        for item in try phone.all(AssetTrade.self) { phone.context.delete(item) }
        for item in try phone.all(Budget.self) { phone.context.delete(item) }
        for item in try phone.all(RecurringRule.self) { phone.context.delete(item) }
        for item in try phone.all(DebtRecord.self) { phone.context.delete(item) }
        for item in try phone.all(Person.self) { phone.context.delete(item) }
        for item in try phone.all(RentContract.self) { phone.context.delete(item) }
        for item in try phone.all(Loan.self) { phone.context.delete(item) }
        for item in try phone.all(Goal.self) { phone.context.delete(item) }
        for item in try phone.all(SavingsPlan.self) { phone.context.delete(item) }
        for item in try phone.all(PriceSnapshot.self) { phone.context.delete(item) }
        for item in try phone.all(PriceAlert.self) { phone.context.delete(item) }
        try phone.context.save()
        try await sync(mac, phone)
        let left = try counts(mac)
        #expect(left == Array(repeating: 0, count: 12), "\(left)")
    }

    /// iCloud'un yaptığı gibi: `from`daki kayıtların kopyaları, kendi damgalarıyla, `to`ya ayrı nesneler olarak iner.
    private func importCopies(from: Device, to: ModelContext) throws {
        var accounts: [PersistentIdentifier: LedgerAccount] = [:], categories: [PersistentIdentifier: LedgerCategory] = [:]
        for item in try from.all(LedgerAccount.self) {
            let copy = LedgerAccount(name: item.name, kind: item.kind, currency: item.currency, openingBalance: item.openingBalance.amount)
            (copy.id, copy.createdAt, copy.seedKey, copy.mergedIntoID, copy.isArchived) = (item.id, item.createdAt, item.seedKey, item.mergedIntoID, item.isArchived)
            to.insert(copy)
            accounts[item.persistentModelID] = copy
        }
        for item in try from.all(LedgerCategory.self).sorted(by: { $0.parent == nil && $1.parent != nil }) {
            let copy = LedgerCategory(name: item.name, kind: item.kind, symbol: item.symbol, color: .gray, seedKey: item.seedKey)
            (copy.id, copy.seededAt, copy.mergedIntoID, copy.isArchived) = (item.id, item.seededAt, item.mergedIntoID, item.isArchived)
            to.insert(copy)
            copy.parent = item.parent.flatMap { categories[$0.persistentModelID] }
            categories[item.persistentModelID] = copy
        }
        for item in try from.all(LedgerTransaction.self) {
            let copy = LedgerTransaction(date: item.date, amount: item.amount, kind: item.kind)
            (copy.id, copy.createdAt, copy.updatedAt, copy.merchant) = (item.id, item.createdAt, item.updatedAt, item.merchant)
            to.insert(copy)
            copy.account = item.account.flatMap { accounts[$0.persistentModelID] }
            copy.category = item.category.flatMap { categories[$0.persistentModelID] }
        }
        for item in try from.all(Person.self) {
            let copy = Person(name: item.name, contactID: nil)
            (copy.id, copy.createdAt) = (item.id, item.createdAt)
            to.insert(copy)
        }
        try to.save()
    }

    @Test("Yakından eşitlenen iki cihazda sonra iCloud açılırsa kayıtlar çiftlenmez; iki cihaz aynı kopyayı bırakır")
    func iCloudAfterNearbySync() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        let bank = LedgerAccount(name: "Banka", kind: .bank, currency: .TRY, openingBalance: 1_000, sortIndex: 1)
        let custom = LedgerCategory(name: "Hobi", kind: .expense, symbol: "star", color: .gray)
        mac.context.insert(bank)
        mac.context.insert(custom)
        mac.context.insert(Person(name: "Ayşe", contactID: nil))
        try mac.context.save()
        try mac.ledger.save(TransactionDraft(amount: 40, date: now, account: bank.ref, category: custom.ref, merchant: "Banka gideri"), now: now)
        try add("Nakit gideri", 60, to: mac)
        try await sync(mac, phone)
        try edit(try #require(try phone.all(LedgerTransaction.self).first { $0.merchant == "Nakit gideri" }), 75, at: 300, on: phone)

        // Kopyalar iki cihaza farklı sırada iner.
        let first = Device(try containers.make()), second = Device(try containers.make())
        try importCopies(from: mac, to: first.context)
        try importCopies(from: phone, to: first.context)
        try importCopies(from: phone, to: second.context)
        try importCopies(from: mac, to: second.context)
        var kept: [[Date]] = []
        for device in [first, second] {
            for _ in 0..<2 {
                try SeedMerger.merge(device.context)
                let transactions = try device.all(LedgerTransaction.self)
                #expect(transactions.map(\.amount.amount).sorted() == [40, 75])
                #expect(transactions.allSatisfy { $0.account?.mergedIntoID == nil && $0.category?.mergedIntoID == nil && $0.account != nil && $0.category != nil })
                let accounts = try device.all(LedgerAccount.self).filter { $0.mergedIntoID == nil }
                #expect(accounts.map(\.name).sorted() == ["Banka", "Nakit"])
                #expect(accounts.map(\.openingBalance.amount).reduce(0, +) == 1_000)
                let categories = try device.all(LedgerCategory.self).filter { $0.mergedIntoID == nil }
                #expect(categories.count { $0.name == "Hobi" } == 1)
                #expect(Set(categories.compactMap(\.seedKey)).count == categories.count - 1)
                #expect(try device.all(Person.self).count == 1)
            }
            kept.append(try device.all(LedgerTransaction.self).map(\.createdAt).sorted() + device.all(Person.self).map(\.createdAt))
        }
        #expect(kept[0] == kept[1])
    }

    @Test("Biri ortak hâli kaydedemeden kapansa da bir önceki ortak hâlden sürer")
    func recoversFromLostBaseline() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try add("A", 1, to: mac)
        try await sync(mac, phone)
        let earlier = try Data(contentsOf: phone.file)
        try add("B", 2, to: mac)
        try await sync(mac, phone)
        try earlier.write(to: phone.file)   // telefon son ortak hâli kaydedememiş gibi
        try phone.ledger.delete(try #require(try phone.all(LedgerTransaction.self).first { $0.merchant == "A" }))
        try await sync(mac, phone)
        #expect(try mac.merchants() == ["B"])
    }

    @Test("Vazgeçince iki tarafta da hiçbir kayıt değişmez")
    func declineChangesNothing() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try add("Mac", 1, to: mac)
        let (left, right) = Pipe.pair()
        let (first, second) = (mac.session(left, isInitiator: true), phone.session(right, isInitiator: false))
        async let one: Void = first.run()
        async let two: Void = second.run()
        try await wait(first, until: isConfirm)
        try await wait(second, until: isConfirm)
        first.confirm()
        second.cancel()
        _ = await (one, two)
        #expect(first.state == .failed(.declined) && second.state == .failed(.declined))
        #expect(try phone.merchants().isEmpty)
        #expect(mac.backups == 0 && phone.backups == 0)
    }

    @Test("Araya giren anahtarı değiştirirse iki ekranda farklı kod çıkar; onaylansa bile kayıt açılmaz")
    func tamperingShowsDifferentCodes() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try add("Gizli", 1, to: mac)
        // Telefonun yanıtındaki adı değiştir: taahhüt tutar ama açık iletiler farklıdır.
        let (right, left) = Pipe.pair { data in
            String(data: data, encoding: .utf8).map { Data($0.replacingOccurrences(of: "\"iPhone\"", with: "\"iPhona\"").utf8) } ?? data
        }
        let (first, second) = (mac.session(left, isInitiator: true), phone.session(right, isInitiator: false))
        async let one: Void = first.run()
        async let two: Void = second.run()
        try await wait(first, until: isConfirm)
        try await wait(second, until: isConfirm)
        #expect(first.state != second.state)
        first.confirm()
        second.confirm()
        _ = await (one, two)
        for session in [first, second] {
            guard case .failed = session.state else { Issue.record("\(session.state)"); continue }
        }
        #expect(try phone.merchants().isEmpty)
    }

    @Test("Şifre: aynı ileti ikinci kez ya da sırası değişmiş açılmaz")
    func cipherRejectsReplay() throws {
        let a = NearbyKeys(), b = NearbyKeys()
        var left = try a.secrets(peer: b.publicKey, transcript: [Data([1])], isInitiator: true).cipher
        var right = try b.secrets(peer: a.publicKey, transcript: [Data([1])], isInitiator: false).cipher
        let first = try left.seal(Data("bir".utf8)), second = try left.seal(Data("iki".utf8))
        #expect(throws: (any Error).self) { try right.open(second) }
        #expect(try right.open(first) == Data("bir".utf8))
        #expect(throws: (any Error).self) { try right.open(first) }
        #expect(try right.open(second) == Data("iki".utf8))
    }

    @Test("Gerçek TCP bağlantısı üstünde baştan sona")
    func overRealConnection() async throws {
        let mac = try device(), phone = try device(seededAt: 500)
        try DemoData.load(into: mac.context, now: now)
        let listener = try NWListener(using: .tcp)
        let (stream, continuation) = AsyncStream<NWConnection>.makeStream()
        listener.newConnectionHandler = { continuation.yield($0) }
        let (ready, isReady) = AsyncStream<Void>.makeStream()
        listener.stateUpdateHandler = { if case .ready = $0 { isReady.yield() } }
        listener.start(queue: .main)
        defer { listener.cancel() }
        for await _ in ready { break }
        let left = NearbyConnection(NWConnection(host: "127.0.0.1", port: try #require(listener.port), using: .tcp))
        left.start()
        var incoming = stream.makeAsyncIterator()
        let right = NearbyConnection(try #require(await incoming.next()))
        right.start()

        let (first, second) = (mac.session(left, isInitiator: true), phone.session(right, isInitiator: false))
        async let one: Void = first.run()
        async let two: Void = second.run()
        try await wait(first, until: isConfirm)
        try await wait(second, until: isConfirm)
        first.confirm()
        second.confirm()
        _ = await (one, two)
        guard case .finished(let summary) = second.state else { Issue.record("\(second.state)"); return }
        #expect(summary.isComplete && summary.received.added > 50)
        #expect(try phone.merchants() == mac.merchants())
    }
}
