import Foundation
import Network
import Observation
import SwiftData
#if os(iOS)
import UIKit
#endif

/// Yakındaki, aynı ekranı açık olan Kumbara cihazı.
public struct NearbyPeer: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    var endpoint: NWEndpoint
}

/// Aynı ağdaki ya da doğrudan erişilebilen cihazları bulur ve bağlanır. Yalnız ekran açıkken çalışır.
@MainActor
@Observable
public final class NearbyFinder {
    static let service = "_kumbara-sync._tcp"

    public private(set) var peers: [NearbyPeer] = []
    public private(set) var session: NearbySession?
    /// Yerel ağ izni verilmemiş.
    public private(set) var isDenied = false

    private let context: ModelContext
    private let file: URL?
    private let willApply: (Data) throws -> Void
    /// Her açılışta yeni: ağda kalıcı bir cihaz kimliği duyurulmaz.
    private let tag = UUID().uuidString
    private var listener: NWListener?
    private var browser: NWBrowser?

    public init(context: ModelContext, baselineFile: URL?, willApply: @escaping (Data) throws -> Void) {
        self.context = context
        file = baselineFile
        self.willApply = willApply
    }

    public static var deviceName: String {
        #if os(iOS)
        UIDevice.current.name
        #else
        Host.current().localizedName ?? "Mac"
        #endif
    }

    private static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 15
        // Uykuya geçen ya da uzaklaşan cihaz sonsuza dek beklenmesin.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    public func start() {
        guard listener == nil, browser == nil else { return }
        isDenied = false
        startListening()
        startBrowsing()
    }

    public func stop() {
        listener?.cancel()
        browser?.cancel()
        (listener, browser) = (nil, nil)
        peers = []
        session?.cancel()
    }

    /// Biten eşitlemeden sonra listeye döner.
    public func dismissSession() {
        session?.cancel()
        session = nil
    }

    public func connect(to peer: NearbyPeer) {
        guard session == nil || session?.isOver == true else { return }
        begin(NWConnection(to: peer.endpoint, using: Self.parameters), isInitiator: true)
    }

    private func begin(_ connection: NWConnection, isInitiator: Bool) {
        let channel = NearbyConnection(connection)
        let new = NearbySession(channel: channel, context: context, isInitiator: isInitiator, name: Self.deviceName,
                                baselines: NearbyBaselines(file: file), willApply: willApply)
        session = new
        channel.start()
        Task { await new.run() }
    }

    private func startListening() {
        guard let listener = try? NWListener(using: Self.parameters) else { return }
        listener.service = NWListener.Service(name: Self.deviceName, type: Self.service, txtRecord: NWTXTRecord(["tag": tag]))
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                // Aynı anda tek eşitleme: sürerken gelen bağlantı reddedilir.
                guard let self, self.session == nil else { return connection.cancel() }
                self.begin(connection, isInitiator: false)
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .waiting(let error), .failed(let error): self?.note(error)
                default: break
                }
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func startBrowsing() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: Self.parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isDenied = false
                self.peers = results.compactMap { result in
                    guard case .service(let name, _, _, _) = result.endpoint, case .bonjour(let text) = result.metadata,
                          let tag = text["tag"], tag != self.tag else { return nil }
                    return NearbyPeer(id: tag, name: name, endpoint: result.endpoint)
                }
                .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                case .waiting(let error), .failed(let error): self?.note(error)
                default: break
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func note(_ error: NWError) {
        if case .dns(let code) = error, code == -65570 { isDenied = true }  // kDNSServiceErr_PolicyDenied
    }
}

/// TCP üstünde bütün iletiler: 4 baytlık uzunluk, ardından içerik.
final class NearbyConnection: NearbyChannel {
    static let limit = 128 * 1024 * 1024
    private let connection: NWConnection

    init(_ connection: NWConnection) { self.connection = connection }

    func start() {
        connection.stateUpdateHandler = { [connection] state in
            // Cihaz kaybolduysa bekleme durumunda kalmaz; bekleyen okuma ve yazmalar hatayla döner.
            if case .waiting = state { connection.cancel() }
        }
        connection.start(queue: .main)
    }

    func close() { connection.cancel() }

    func send(_ data: Data) async throws {
        let frame = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.send(content: frame, completion: .contentProcessed { error in
                if error == nil { continuation.resume() } else { continuation.resume(throwing: NearbyError.disconnected) }
            })
        }
    }

    func receive() async throws -> Data {
        let header = try await read(4)
        let count = header.reduce(0) { $0 << 8 | Int($1) }
        guard count > 0, count <= Self.limit else { throw NearbyError.protocolMismatch }
        return try await read(count)
    }

    private func read(_ count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, _ in
                if let data, data.count == count { continuation.resume(returning: data) } else { continuation.resume(throwing: NearbyError.disconnected) }
            }
        }
    }
}
