import CryptoKit
import Foundation

/// Eşleşme ve şifreleme (specs/09 §3.3). Tek kullanımlık X25519 anahtarları; araya giren biri olmadığını iki ekrandaki
/// aynı 6 haneli kod gösterir. Başlatan taraf anahtarını önce özetle taahhüt eder: araya giren, kod tutana kadar
/// anahtar deneyemez.
struct NearbyKeys: Sendable {
    private let key = Curve25519.KeyAgreement.PrivateKey()
    let nonce = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
    var publicKey: Data { key.publicKey.rawRepresentation }

    static func commitment(publicKey: Data, nonce: Data) -> Data { Data(SHA256.hash(data: publicKey + nonce)) }

    /// `transcript`: iki tarafın gönderdiği bütün açık iletiler, sırayla.
    func secrets(peer: Data, transcript: [Data], isInitiator: Bool) throws -> (code: String, cipher: NearbyCipher) {
        var hash = SHA256()
        for part in transcript {
            withUnsafeBytes(of: UInt64(part.count).bigEndian) { hash.update(bufferPointer: $0) }
            hash.update(data: part)
        }
        let salt = Data(hash.finalize())
        let shared = try key.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: peer))
        func derive(_ label: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("kumbara-yakin \(label)".utf8), outputByteCount: 32)
        }
        let number = derive("kod").withUnsafeBytes { $0.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) } } % 1_000_000
        let (forward, backward) = (derive("ileri"), derive("geri"))
        return (String(format: "%06d", Int(number)),
                NearbyCipher(sealing: isInitiator ? forward : backward, opening: isInitiator ? backward : forward))
    }
}

/// Her yönün kendi anahtarı ve sayacı var: ileti tekrarlanamaz, sırası değiştirilemez.
struct NearbyCipher: Sendable {
    private let sealing: SymmetricKey
    private let opening: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(sealing: SymmetricKey, opening: SymmetricKey) {
        self.sealing = sealing
        self.opening = opening
    }

    private static func nonce(_ counter: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: counter.bigEndian) { Data($0) })
    }

    mutating func seal(_ data: Data) throws -> Data {
        let box = try ChaChaPoly.seal(data, using: sealing, nonce: Self.nonce(sent))
        sent += 1
        return box.ciphertext + box.tag
    }

    mutating func open(_ data: Data) throws -> Data {
        guard data.count >= 16 else { throw NearbyError.protocolMismatch }
        let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(received), ciphertext: data.dropLast(16), tag: data.suffix(16))
        let result = try ChaChaPoly.open(box, using: opening)
        received += 1
        return result
    }
}
