import Foundation
import Observation
import SwiftData

public enum NearbyError: Error, Equatable, Sendable {
    /// İki cihazdaki Kumbara sürümleri farklı.
    case versionMismatch
    case protocolMismatch
    /// Öteki kullanıcı kodu onaylamadı ya da vazgeçti.
    case declined
    case disconnected
    /// Eşitleme sürerken bu cihazda kayıt değişti ya da iki cihaz aynı sonuca varmadı; hiçbir şey değişmedi.
    case changedMeanwhile
}

/// Sıralı, bütün iletiler taşıyan bağlantı. Şifreleme bunun üstündedir.
protocol NearbyChannel: Sendable {
    func send(_ data: Data) async throws
    func receive() async throws -> Data
    func close()
}

/// İki cihazın son ortak hâlleri; yalnız özet, bu cihazda durur.
public struct NearbyBaselines: Sendable {
    struct Baseline: Codable, Sendable {
        var id: String
        var prints: [String: NearbyPrint]
    }
    private struct Contents: Codable {
        var deviceID = UUID()
        var peers: [String: [Baseline]] = [:]
    }

    let file: URL?
    let deviceID: UUID
    private var peers: [String: [Baseline]]

    /// `file == nil`: yalnız bellekte (test).
    public init(file: URL?) {
        self.file = file
        let saved = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Contents.self, from: $0) }
        let contents = saved ?? Contents()
        deviceID = contents.deviceID
        peers = contents.peers
        if saved == nil { try? save() }
    }

    public static var standardFile: URL { URL.applicationSupportDirectory.appending(path: "yakin-esitleme.json") }

    func baselines(for peer: UUID) -> [Baseline] { peers[peer.uuidString] ?? [] }

    /// Son üçü tutulur: bir taraf kaydedemeden kapanırsa iki cihaz bir önceki ortak hâlde buluşur.
    mutating func add(_ baseline: Baseline, for peer: UUID) throws {
        let kept = baselines(for: peer).filter { $0.id != baseline.id }
        peers[peer.uuidString] = [baseline] + kept.prefix(2)
        try save()
    }

    private func save() throws {
        guard let file else { return }
        var contents = Contents(deviceID: deviceID)
        contents.peers = peers
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(contents).write(to: file, options: .atomic)
    }
}

/// Tek bir eşitleme: tanışma, kod onayı, kayıt alışverişi, birleştirme (specs/09 §3.3).
@MainActor
@Observable
public final class NearbySession {
    public struct Summary: Equatable, Sendable {
        public var received: NearbyChanges
        public var sent: NearbyChanges
        /// İki cihaz eşitleme sonunda birebir aynı mı.
        public var isComplete: Bool
    }

    public enum State: Equatable, Sendable {
        case connecting
        case confirm(code: String)
        case waitingForPeer(code: String)
        case syncing
        case finished(Summary)
        case failed(NearbyError)
    }

    public private(set) var state = State.connecting
    public private(set) var peerName = ""

    private let channel: any NearbyChannel
    private let context: ModelContext
    private let isInitiator: Bool
    private let name: String
    private let baselines: NearbyBaselines
    private let willApply: (Data) throws -> Void
    private var cipher: NearbyCipher?
    private var decision: CheckedContinuation<Void, any Error>?
    private var isCancelled = false

    /// `willApply`: bu cihazdaki kayıtlar değişmeden hemen önce, o anki tam yedekle çağrılır; hata verirse eşitleme durur.
    init(channel: any NearbyChannel, context: ModelContext, isInitiator: Bool, name: String, baselines: NearbyBaselines,
         willApply: @escaping (Data) throws -> Void) {
        self.channel = channel
        self.context = context
        self.isInitiator = isInitiator
        self.name = name
        self.baselines = baselines
        self.willApply = willApply
    }

    // MARK: Kullanıcı

    public func confirm() {
        guard case .confirm(let code) = state else { return }
        state = .waitingForPeer(code: code)
        decide(.success(()))
    }

    public func cancel() {
        guard !isOver else { return }
        isCancelled = true
        decide(.failure(NearbyError.declined))
        channel.close()
    }

    public var isOver: Bool {
        switch state {
        case .finished, .failed: true
        default: false
        }
    }

    private func decide(_ result: Result<Void, any Error>) {
        decision?.resume(with: result)
        decision = nil
    }

    // MARK: Akış

    func run() async {
        do {
            let peer = try await introduce()
            try await confirmBothSides()
            state = .syncing
            state = .finished(try await exchange(with: peer))
        } catch {
            state = .failed(isCancelled ? .declined : (error as? NearbyError) ?? .disconnected)
        }
        channel.close()
    }

    private struct Hello: Codable {
        var format: Int
        var deviceID: UUID
        var name: String
        /// Başlatan taraf yalnız taahhüdünü, kabul eden anahtarını gönderir.
        var commitment: Data?
        var key: Data?
        var nonce: Data?
    }
    private struct Reveal: Codable { var key: Data; var nonce: Data }

    private func introduce() async throws -> UUID {
        let keys = NearbyKeys()
        var hello = Hello(format: ExchangeStore.nearbyFormat, deviceID: baselines.deviceID, name: name)
        let mine: Data, theirs: Data, reveal: Data, peer: Hello, peerKey: Data
        if isInitiator {
            hello.commitment = NearbyKeys.commitment(publicKey: keys.publicKey, nonce: keys.nonce)
            mine = try JSONEncoder().encode(hello)
            try await channel.send(mine)
            theirs = try await channel.receive()
            peer = try decodeHello(theirs)
            guard let key = peer.key else { throw NearbyError.protocolMismatch }
            peerKey = key
            reveal = try JSONEncoder().encode(Reveal(key: keys.publicKey, nonce: keys.nonce))
            try await channel.send(reveal)
        } else {
            theirs = try await channel.receive()
            hello.key = keys.publicKey
            hello.nonce = keys.nonce
            mine = try JSONEncoder().encode(hello)
            // Sürüm farklıysa öteki taraf da nedenini öğrensin diye yanıt önce gider.
            try await channel.send(mine)
            peer = try decodeHello(theirs)
            reveal = try await channel.receive()
            let opened = try decode(Reveal.self, reveal)
            guard peer.commitment == NearbyKeys.commitment(publicKey: opened.key, nonce: opened.nonce) else {
                throw NearbyError.protocolMismatch
            }
            peerKey = opened.key
        }
        let transcript = isInitiator ? [mine, theirs, reveal] : [theirs, mine, reveal]
        let secrets = try keys.secrets(peer: peerKey, transcript: transcript, isInitiator: isInitiator)
        cipher = secrets.cipher
        peerName = String(peer.name.prefix(60))
        state = .confirm(code: secrets.code)
        return peer.deviceID
    }

    private func decodeHello(_ data: Data) throws -> Hello {
        let hello = try decode(Hello.self, data)
        guard hello.format == ExchangeStore.nearbyFormat else { throw NearbyError.versionMismatch }
        return hello
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw NearbyError.protocolMismatch }
    }

    private func send(_ value: some Encodable) async throws {
        guard let sealed = try cipher?.seal(JSONEncoder().encode(value)) else { throw NearbyError.protocolMismatch }
        try await channel.send(sealed)
    }

    private func receive<T: Decodable>(_ type: T.Type) async throws -> T {
        let data = try await channel.receive()
        guard let opened = try cipher?.open(data) else { throw NearbyError.protocolMismatch }
        return try decode(type, opened)
    }

    /// Kayıt göndermeden önce iki kullanıcı da kodun aynı olduğunu onaylar. Beklerken öteki vazgeçerse hemen öğrenilir.
    private func confirmBothSides() async throws {
        let peerConfirmed = Task { () throws -> Void in
            do {
                guard try await receive(String.self) == "onay" else { throw NearbyError.protocolMismatch }
            } catch {
                let reason = error is NearbyError && error as? NearbyError != .disconnected ? error : NearbyError.declined
                decide(.failure(reason))
                throw reason
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            if isCancelled { continuation.resume(throwing: NearbyError.declined) } else { decision = continuation }
        }
        // Bu aşamada kopan bağlantı, ötekinin vazgeçmesidir.
        do { try await send("onay") } catch { throw NearbyError.declined }
        try await peerConfirmed.value
    }

    private struct Offer: Codable {
        var records: NearbyRecords
        var baselines: [String]
    }

    private func exchange(with peer: UUID) async throws -> Summary {
        let store = ExchangeStore(context: context)
        if context.hasChanges { try context.save() }
        let mine = try store.nearbyRecords()
        let known = baselines.baselines(for: peer)

        // Aynı anda gönderip al: iki taraf da yalnız gönderirse büyük veride tamponlar dolup kilitlenirdi.
        let offer = Offer(records: mine, baselines: known.map(\.id))
        let sending = Task { try await send(offer) }
        let theirs = try await receive(Offer.self)
        try await sending.value

        // İki cihaz aynı ortak hâli seçsin diye sıra başlatanındır.
        let (first, second) = isInitiator ? (offer.baselines, theirs.baselines) : (theirs.baselines, offer.baselines)
        let common = first.first { second.contains($0) }
        let base = known.first { $0.id == common }?.prints
        let result = NearbyMerge.merge(base: base, initiator: isInitiator ? mine : theirs.records,
                                       responder: isInitiator ? theirs.records : mine)

        // Uygulamadan önce: sonuçlar aynı mı ve bu arada burada kayıt değişti mi.
        let unchanged = try store.nearbyRecords() == mine
        try await send(unchanged ? NearbyPrint.digest(result.records) : "")
        let planned = try await receive(String.self)
        guard unchanged, planned == NearbyPrint.digest(result.records), try store.nearbyRecords() == mine else {
            throw NearbyError.changedMeanwhile
        }

        if result.records != mine {
            try willApply(try store.backupJSON())
            try store.applyNearby(result, over: mine)
        }
        let after = try store.nearbyRecords()
        let id = NearbyPrint.digest(after)

        // Bundan sonra kopan bağlantı veri kaybettirmez; yalnız ortak hâl kaydedilmez ve sonraki eşitleme öncekinden sürer.
        var isComplete = false
        if (try? await send(id)) != nil, let other = try? await receive(String.self), other == id {
            var baselines = baselines
            isComplete = (try? baselines.add(.init(id: id, prints: NearbyMerge.prints(after)), for: peer)) != nil
            // Öteki taraf son iletiyi okumadan bağlantı kapanmasın.
            if (try? await send("bitti")) != nil { _ = try? await receive(String.self) }
        }
        return Summary(received: NearbyChanges(from: mine, to: result),
                       sent: NearbyChanges(from: theirs.records, to: result), isComplete: isComplete)
    }
}
