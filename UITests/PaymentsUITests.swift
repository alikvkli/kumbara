import XCTest

/// Özet › Ödemeler › kart ayrıntısı gezintisi (specs/06 §10).
///
/// Gerileme testi: Ödemeler hem NavigationLink hem router'a bağlı navigationDestination(isPresented:)
/// ile açılabiliyordu; Ödemeler'den kart ayrıntısına geçince uygulama yanıt vermez oluyordu.
final class PaymentsUITests: XCTestCase {
    @MainActor
    func testCardDetailOpensFromPayments() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        let payments = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Ödemeler")).firstMatch
        XCTAssertTrue(payments.waitForExistence(timeout: 15))
        payments.tap()
        XCTAssertTrue(app.navigationBars["Ödemeler"].waitForExistence(timeout: 10))

        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kredi kartı")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(app.navigationBars["Kredi kartı"].waitForExistence(timeout: 10),
                      "Ödemeler'den kart ayrıntısı açılmadı")

        // Geri dönüş de çalışmalı (gezinti döngüsü olmasın).
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Ödemeler"].waitForExistence(timeout: 10))
    }
}
