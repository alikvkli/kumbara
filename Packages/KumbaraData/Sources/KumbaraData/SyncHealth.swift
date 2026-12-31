import CloudKit
import Foundation

/// Kullanıcının bilmesi gereken eşitleme sorunu (specs/09 §1.4).
public enum SyncProblem: String, Codable, Sendable {
    /// iCloud depolaması dolu; kayıtlar buluta gitmiyor.
    case storageFull
    /// Cihazda iCloud hesabı kapalı.
    case noAccount
    /// Başka bir nedenle uzun süredir eşitlenemiyor.
    case stopped

    /// Hatanın içinde (toplu işlemde kayıt başına hatalar, iç içe hatalar) bilinen bir neden arar.
    /// Bağlantı kopması gibi geçici ya da bilinmeyen nedenlerde `nil`.
    public static func known(in error: any Error) -> SyncProblem? { known(in: error as NSError, depth: 0) }

    private static func known(in error: NSError, depth: Int) -> SyncProblem? {
        guard depth < 5 else { return nil }
        if error.domain == CKErrorDomain {
            switch CKError.Code(rawValue: error.code) {
            case .quotaExceeded: return .storageFull
            case .notAuthenticated: return .noAccount
            default: break
            }
        }
        // Core Data, hesap yokken eşitlemeyi kurarken bu kodu verir.
        if error.domain == NSCocoaErrorDomain, error.code == 134_400 { return .noAccount }
        var nested = error.underlyingErrors.map { $0 as NSError }
        if let partial = error.userInfo[CKPartialErrorsByItemIDKey] as? [AnyHashable: any Error] {
            nested += partial.values.map { $0 as NSError }
        }
        let found = nested.compactMap { known(in: $0, depth: depth + 1) }
        return found.contains(.storageFull) ? .storageFull : found.first
    }
}

/// Son eşitleme olaylarının özeti. Gönderme ve indirme ayrı izlenir: iCloud doluyken indirme başarılı olmaya devam eder.
public struct SyncHealth: Codable, Equatable, Sendable {
    public enum Direction: Sendable { case upload, download }

    struct Failure: Codable, Equatable, Sendable {
        var since: Date
        var problem: SyncProblem?
    }

    /// Nedeni bilinmeyen hata ancak bu kadar sürerse gösterilir; sistem kısa kopmaları kendisi düzeltir.
    static let patience: TimeInterval = 24 * 60 * 60

    var upload: Failure?
    var download: Failure?
    public private(set) var lastSuccess: Date?

    public init() {}

    /// `error == nil` başarıdır ve o yöndeki sorunu kapatır.
    public mutating func record(_ direction: Direction, error: (any Error)?, at date: Date = .now) {
        let path: WritableKeyPath<SyncHealth, Failure?> = direction == .upload ? \.upload : \.download
        guard let error else {
            self[keyPath: path] = nil
            lastSuccess = date
            return
        }
        // Bilinen neden, ardından gelen bağlantı hatasıyla unutulmaz; ancak başarıyla kapanır.
        let problem = SyncProblem.known(in: error) ?? self[keyPath: path]?.problem
        self[keyPath: path] = Failure(since: self[keyPath: path]?.since ?? date, problem: problem)
    }

    public func problem(now: Date = .now) -> SyncProblem? {
        let failures = [upload, download].compactMap { $0 }
        if let known = failures.compactMap(\.problem).first { return known }
        return failures.contains { now.timeIntervalSince($0.since) >= Self.patience } ? .stopped : nil
    }
}
