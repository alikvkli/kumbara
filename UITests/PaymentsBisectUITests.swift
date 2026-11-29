import XCTest

/// GEÇİCİ tanı testleri: Özet › Ödemeler açılınca uygulama boşa çıkmıyor (PaymentsUITests). Her test
/// Ödemeler'in yalnız bir bölümünü çizer (`-payments-only=`, yalnız DEBUG); hangisinin kilitlendiği tek
/// CI koşusunda görünür. Neden bulununca bu dosya ve `-payments-only` kaldırılır.
final class PaymentsBisectUITests: XCTestCase {
    @MainActor
    private func openPayments(only parts: String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-payments-only=\(parts)",
                                "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        let payments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ödemeler")).firstMatch
        XCTAssertTrue(payments.waitForExistence(timeout: 15))
        payments.tap()
        XCTAssertTrue(app.navigationBars["Ödemeler"].waitForExistence(timeout: 15), "Ödemeler açılmadı: \(parts)")
    }

    /// Hiçbir bölüm çizilmez; hesaplamalar yine yapılır. Bu da kilitlenirse sorun çizimde değil.
    @MainActor func testNone() { openPayments(only: "") }
    @MainActor func testHeader() { openPayments(only: "header") }
    @MainActor func testCards() { openPayments(only: "cards") }
    @MainActor func testLinks() { openPayments(only: "links") }
    @MainActor func testGrid() { openPayments(only: "grid") }
    @MainActor func testList() { openPayments(only: "list,pending") }

    /// Kontrol: Özet'ten eskiden beri var olan bir sayfa. Bu da kilitlenirse sorun Özet'te.
    @MainActor
    func testReportsFromSummary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        let reports = app.buttons["Aylık raporlar"].firstMatch
        for _ in 0..<6 where !(reports.exists && reports.isHittable) { app.swipeUp() }
        XCTAssertTrue(reports.waitForExistence(timeout: 5))
        reports.tap()
        XCTAssertTrue(app.navigationBars["Aylık raporlar"].waitForExistence(timeout: 15), "Özet'ten rapor listesi açılmadı")
    }
}
