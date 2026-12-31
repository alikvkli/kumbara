import XCTest

/// Ödemeler › kart ayrıntısı gezintisi (specs/06 §10).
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

        let payments = app.tabBars.buttons["Ödemeler"]
        XCTAssertTrue(payments.waitForExistence(timeout: 15))
        payments.tap()
        XCTAssertTrue(app.navigationBars["Ödemeler"].waitForExistence(timeout: 10))

        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Kredi kartı")).firstMatch
        // Kartlar yaklaşan ödemelerin altında; satır ekrana gelmeden oluşmaz.
        for _ in 0..<8 where !(card.exists && card.isHittable && card.frame.maxY < app.frame.maxY - 120) { app.swipeUp(velocity: .slow) }
        Thread.sleep(forTimeInterval: 1.5)  // kaydırma dursun; yoksa dokunuş kaydırmayı durdurur
        XCTAssertTrue(card.exists)
        card.tap()
        XCTAssertTrue(app.navigationBars["Kredi kartı"].waitForExistence(timeout: 10),
                      "Ödemeler'den kart ayrıntısı açılmadı")

        // Gelecek taksitler ay ay: ilk ay açık, ikinci ay kapalı gelir ve dokununca açılır.
        let months = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", ".*20[0-9]{2}.*[0-9]+ taksit.*"))
        for _ in 0..<8 where !(months.firstMatch.exists && months.firstMatch.isHittable) { app.swipeUp(velocity: .slow) }
        app.swipeUp(velocity: .slow)
        Thread.sleep(forTimeInterval: 1.5)
        // Bir satır birden çok öğe olarak görünebilir; ay, etiketiyle ayırt edilir.
        let first = months.firstMatch.label
        let second = months.matching(NSPredicate(format: "label != %@ AND NOT label BEGINSWITH %@", first, String(first.prefix(9)))).firstMatch
        XCTAssertTrue(second.exists, "Taksitler aylara ayrılmadı")
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Ev Elektronik"))
        let before = rows.count
        let collapsed = XCTAttachment(screenshot: app.screenshot())
        collapsed.lifetime = .keepAlways
        add(collapsed)
        second.tap()
        let more = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > %d", before), object: rows)
        XCTAssertEqual(XCTWaiter.wait(for: [more], timeout: 5), .completed, "Ay dokununca açılmadı")
        let expanded = XCTAttachment(screenshot: app.screenshot())
        expanded.lifetime = .keepAlways
        add(expanded)

        // Geri dönüş de çalışmalı (gezinti döngüsü olmasın).
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Ödemeler"].waitForExistence(timeout: 10))
    }

    /// Vadesi gelmiş tekrar Ödemeler'den çıkmadan onaylanır (specs/06 §10).
    @MainActor
    func testPendingDraftIsApprovedInPayments() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        let payments = app.tabBars.buttons["Ödemeler"]
        XCTAssertTrue(payments.waitForExistence(timeout: 15))
        payments.tap()
        XCTAssertTrue(app.navigationBars["Ödemeler"].waitForExistence(timeout: 10))

        let approve = app.buttons.matching(identifier: "draft.approve")
        XCTAssertTrue(approve.firstMatch.waitForExistence(timeout: 10), "Onay düğmesi Ödemeler'de yok")
        let before = approve.count
        approve.firstMatch.tap()
        let fewer = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count < %d", before), object: approve)
        XCTAssertEqual(XCTWaiter.wait(for: [fewer], timeout: 5), .completed, "Onaylanan kayıt listeden düşmedi")
        XCTAssertTrue(app.navigationBars["Ödemeler"].exists)
    }

    /// Bütçe'nin sekmesi yok: Özet'ten tek dokunuşla açılır ve geri dönülür. Yaklaşan ödeme satırı sekmeye götürür.
    @MainActor
    func testBudgetAndPaymentsOpenFromSummary() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["Ödemeler"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.tabBars.buttons["Bütçe"].exists)
        let budget = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bugün harcayabileceğin")).firstMatch
        XCTAssertTrue(budget.waitForExistence(timeout: 10))
        budget.tap()
        XCTAssertTrue(app.navigationBars["Bütçe"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Özet"].waitForExistence(timeout: 10))

        let upcoming = app.buttons["summary.upcoming"].firstMatch
        XCTAssertTrue(upcoming.waitForExistence(timeout: 5))
        upcoming.tap()
        XCTAssertTrue(app.navigationBars["Ödemeler"].waitForExistence(timeout: 10))
    }

    /// Kart ödemeleri: Ödemeler'den açılır, ay ay liste görünür, kart ayrıntısına gidip dönülür (specs/08 §3.3).
    @MainActor
    func testCardPaymentsShowMonths() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        XCTAssertTrue(app.tabBars.buttons["Ödemeler"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Ödemeler"].tap()
        let link = app.buttons["payments.cards"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10), "Kart ödemeleri satırı ilk ekranda yok")
        link.tap()
        XCTAssertTrue(app.navigationBars["Kart ödemeleri"].waitForExistence(timeout: 10))

        let bill = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "taksit")).firstMatch
        XCTAssertTrue(bill.waitForExistence(timeout: 5), "Taksitli ay görünmüyor")
        bill.tap()
        XCTAssertTrue(app.navigationBars["Kredi kartı"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Kart ödemeleri"].waitForExistence(timeout: 10))
    }
}
