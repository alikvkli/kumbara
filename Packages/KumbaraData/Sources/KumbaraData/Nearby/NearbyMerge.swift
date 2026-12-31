import CryptoKit
import Foundation

/// JSON değeri; kayıtlar türünden bağımsız karşılaştırılır.
enum JSONValue: Codable, Hashable, Sendable {
    case null, bool(Bool), int(Int), double(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    var string: String? { if case .string(let value) = self { value } else { nil } }
}

typealias NearbyRecord = [String: JSONValue]

/// Deponun kayıt kayıt hâli: "transactions:<kimlik>" → alanlar.
typealias NearbyRecords = [String: NearbyRecord]

/// Son eşitlemede iki cihazda da aynı olan kaydın özeti. Kaydın kendisi saklanmaz.
struct NearbyPrint: Codable, Hashable, Sendable {
    var full: String
    /// Uygulamanın kendiliğinden değiştirdiği alanlar hariç: silinen kayıt, yalnız bu alanları değişti diye geri gelmez.
    var core: String

    init(_ record: NearbyRecord, collection: String) {
        full = Self.digest(record)
        var core = record
        switch collection {
        case "transactions":
            if core["status"] == .string("planned") { core["status"] = .string("posted") }
        case "recurringRules": core["lastDue"] = nil
        case "priceAlerts": for key in ["lastSatisfied", "isActive", "firedAt", "firedPrice"] { core[key] = nil }
        default: break
        }
        self.core = core == record ? full : Self.digest(core)
    }

    static func digest(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data()
        return Data(SHA256.hash(data: data).prefix(16)).base64EncodedString()
    }
}

/// İki cihazın kayıtlarını üç yönlü birleştirir (specs/09 §3.3). Saf ve simetrik: iki cihaz da aynı sonucu bulur.
enum NearbyMerge {
    struct Result: Sendable {
        var records: NearbyRecords
        /// Aynı tohum kaydının gizlenecek kopyası → kalan kayıt ("categories:…" / "accounts:…").
        var aliases: [String: String]
    }

    static func collection(_ key: String) -> String { String(key.prefix { $0 != ":" }) }

    static func prints(_ records: NearbyRecords) -> [String: NearbyPrint] {
        Dictionary(uniqueKeysWithValues: records.map { ($0.key, NearbyPrint($0.value, collection: collection($0.key))) })
    }

    /// `initiator` ve `responder`: eşitlemeyi başlatan ve kabul eden cihaz. `base`: ikisinin son ortak hâli.
    static func merge(base: [String: NearbyPrint]?, initiator: NearbyRecords, responder: NearbyRecords) -> Result {
        var merged: NearbyRecords = [:]
        for key in Set(initiator.keys).union(responder.keys) {
            let name = collection(key)
            let before = base?[key]
            switch (initiator[key], responder[key]) {
            case let (a?, b?):
                if a == b { merged[key] = a; continue }
                let aChanged = before?.full != NearbyPrint(a, collection: name).full
                let bChanged = before?.full != NearbyPrint(b, collection: name).full
                merged[key] = aChanged && bChanged ? newer(a, b, collection: name) : (aChanged ? a : b)
            case let (only?, nil), let (nil, only?):
                // Ortak hâlde vardı ve burada değişmedi: öteki cihaz sildi. Değiştiyse kayıt korunur.
                if let before, before.core == NearbyPrint(only, collection: name).core { continue }
                merged[key] = only
            case (nil, nil): break
            }
        }
        restoreReferences(&merged, initiator, responder)
        let aliases = mergeSeeds(&merged)
        return Result(records: merged, aliases: aliases)
    }

    /// İki cihazda da değişen kayıt: son değiştirilen; zamanı tutulmayanlarda eşitlemeyi başlatan cihazınki.
    private static func newer(_ a: NearbyRecord, _ b: NearbyRecord, collection: String) -> NearbyRecord {
        let field: String? = switch collection {
        case "transactions": "updatedAt"
        case "merchantMemories": "lastUsed"
        case "snapshots": "asOf"
        default: nil
        }
        // ISO 8601, UTC: metin sırası zaman sırasıdır.
        guard let field, let left = a[field]?.string, let right = b[field]?.string else { return a }
        return right > left ? b : a
    }

    private static let references = ["accountID": "accounts", "toAccountID": "accounts", "categoryID": "categories",
                                     "parentID": "categories", "personID": "people"]

    /// Bir cihaz hesabı silmiş, öteki o hesaba işlem eklemişse hesap geri gelir: işlem sahipsiz kalmaz.
    private static func restoreReferences(_ merged: inout NearbyRecords, _ a: NearbyRecords, _ b: NearbyRecords) {
        var pending = Array(merged.values)
        while let record = pending.popLast() {
            for (field, target) in references {
                guard let id = record[field]?.string else { continue }
                let key = "\(target):\(id)"
                guard merged[key] == nil, let lost = a[key] ?? b[key] else { continue }
                merged[key] = lost
                pending.append(lost)
            }
        }
    }

    /// İki cihazın ayrı ayrı oluşturduğu varsayılan kategoriler ve Nakit hesabı teke iner. Kural `SeedMerger` ile aynıdır.
    private static func mergeSeeds(_ merged: inout NearbyRecords) -> [String: String] {
        func groups(_ name: String, where include: (NearbyRecord) -> Bool = { _ in true }) -> [[(key: String, record: NearbyRecord)]] {
            var result: [String: [(key: String, record: NearbyRecord)]] = [:]
            for (key, record) in merged where collection(key) == name && include(record) {
                if let seed = record["seedKey"]?.string { result[seed, default: []].append((key, record)) }
            }
            return result.values.filter { $0.count > 1 }
        }
        func order(_ item: (key: String, record: NearbyRecord), _ date: String) -> (String, String) {
            (item.record[date]?.string ?? "", item.key)
        }
        var aliases: [String: String] = [:]
        for group in groups("categories") {
            let sorted = group.sorted { order($0, "seededAt") < order($1, "seededAt") }
            for loser in sorted.dropFirst() { aliases[loser.key] = sorted[0].key }
        }
        let cash = groups("accounts") {
            $0["kind"] == .string("cash") && $0["currency"] == .string("TRY") && $0["isArchived"] == .bool(false)
        }
        for group in cash {
            func isEmpty(_ item: (key: String, record: NearbyRecord)) -> Bool { item.record["openingBalance"] == .string("0") }
            let sorted = group.sorted {
                isEmpty($0) != isEmpty($1) ? isEmpty($1) : order($0, "createdAt") < order($1, "createdAt")
            }
            // Açılış bakiyesi olan hesap gizlenmez: para kaybolmuş görünürdü.
            for loser in sorted.dropFirst() where isEmpty(loser) { aliases[loser.key] = sorted[0].key }
        }
        guard !aliases.isEmpty else { return [:] }
        for key in aliases.keys { merged[key] = nil }
        for (key, record) in merged {
            for (field, target) in references {
                guard let id = record[field]?.string, let winner = aliases["\(target):\(id)"] else { continue }
                merged[key]?[field] = .string(String(winner.dropFirst(target.count + 1)))
            }
        }
        return aliases
    }
}

/// Bir cihazda ne değişti; kullanıcıya gösterilir. Fiyat geçmişi ve satıcı hafızası sayılmaz.
public struct NearbyChanges: Hashable, Sendable {
    public var added = 0
    public var edited = 0
    public var deleted = 0
    public var isEmpty: Bool { added + edited + deleted == 0 }

    init(from old: NearbyRecords, to result: NearbyMerge.Result) {
        let hidden: Set = ["snapshots", "merchantMemories", "skipped"]
        func counts(_ key: String) -> Bool { !hidden.contains(NearbyMerge.collection(key)) }
        for (key, record) in result.records where counts(key) {
            guard let before = old[key] else {
                // Varsayılan kategorinin öteki cihazdaki kopyası yeni kayıt değildir.
                if !result.aliases.contains(where: { $0.value == key && old[$0.key] != nil }) { added += 1 }
                continue
            }
            // Yalnız kopyası gizlenen kategoriye bağlanan kayıt düzeltme sayılmaz.
            if before != record, !Self.onlyRelinked(before, record, result.aliases) { edited += 1 }
        }
        deleted = old.keys.count { counts($0) && result.records[$0] == nil && result.aliases[$0] == nil }
    }

    private static func onlyRelinked(_ old: NearbyRecord, _ new: NearbyRecord, _ aliases: [String: String]) -> Bool {
        let ids = Set(aliases.keys.map { String($0.drop { $0 != ":" }.dropFirst()) })
        return Set(old.keys).union(new.keys).allSatisfy { field in
            old[field] == new[field] || (old[field]?.string).map(ids.contains) == true
        }
    }
}
