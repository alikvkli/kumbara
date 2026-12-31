import CloudKit
import Foundation
import Testing
@testable import KumbaraData

@Suite("Eşitleme durumu (specs/09 §1.4)")
struct SyncHealthTests {
    private let start = Date(timeIntervalSince1970: 1_798_000_000)
    private func error(_ code: CKError.Code, _ info: [String: Any] = [:]) -> NSError {
        NSError(domain: CKErrorDomain, code: code.rawValue, userInfo: info)
    }

    @Test("Dolu depolama toplu ve iç içe hatada da tanınır")
    func findsNestedQuota() {
        let id = CKRecord.ID(recordName: "a")
        let other = CKRecord.ID(recordName: "b")
        let partial = error(.partialFailure, [CKPartialErrorsByItemIDKey: [id: error(.batchRequestFailed), other: error(.quotaExceeded)]])
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: 134_060, userInfo: [NSUnderlyingErrorKey: partial])
        #expect(SyncProblem.known(in: partial) == .storageFull)
        #expect(SyncProblem.known(in: wrapped) == .storageFull)
        #expect(SyncProblem.known(in: error(.notAuthenticated)) == .noAccount)
        #expect(SyncProblem.known(in: error(.networkUnavailable)) == nil)
    }

    @Test("Dolu depolama hemen görünür; indirme ve bağlantı hatası onu gizlemez, başarılı gönderme kapatır")
    func quotaPersistsUntilUpload() {
        var health = SyncHealth()
        health.record(.upload, error: error(.quotaExceeded), at: start)
        #expect(health.problem(now: start) == .storageFull)
        health.record(.download, error: nil, at: start)
        health.record(.upload, error: error(.networkFailure), at: start)
        #expect(health.problem(now: start) == .storageFull)
        health.record(.upload, error: nil, at: start)
        #expect(health.problem(now: start) == nil)
    }

    @Test("Bağlantı hatası ancak bir gün sürerse gösterilir")
    func transientFailureWaits() {
        var health = SyncHealth()
        health.record(.download, error: error(.networkUnavailable), at: start)
        health.record(.download, error: error(.networkUnavailable), at: start + 3600)
        #expect(health.problem(now: start + 3600) == nil)
        #expect(health.problem(now: start + 25 * 3600) == .stopped)
        health.record(.download, error: nil, at: start + 26 * 3600)
        #expect(health.problem(now: start + 90 * 3600) == nil)
    }
}
