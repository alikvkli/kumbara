import XCTest

/// Uçtan uca yakalama (REQ-C1, C3): paketteki örnek fiş görüntüsü gerçek Vision OCR'ından ve
/// ayrıştırıcıdan geçer; onay ekranında doğru tutar ve satıcı önerilmelidir (AC-C3-1).
final class CaptureUITests: XCTestCase {
    @MainActor
    func testDemoReceiptIsRecognised() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-capture", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        let amount = app.textFields["review.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 30), "Onay ekranı açılmadı (OCR başarısız olabilir)")
        XCTAssertEqual(amount.value as? String, "1.249,90")
        XCTAssertEqual(app.textFields["review.merchant"].value as? String, "Çınar Market")

        if let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            let suffix = ProcessInfo.processInfo.environment["SCREENSHOT_SUFFIX"] ?? "light"
            Thread.sleep(forTimeInterval: 1)
            try XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: directory).appendingPathComponent("ios-9-fis-onay-\(suffix).png"))
        }
    }

    /// Paylaş uzantısı (REQ-C2): gelen kutusundaki dosya uygulama açılınca onaya gelir; onay
    /// ekranı kapanınca dosya silinir ve bir daha gösterilmez.
    @MainActor
    func testSharedReceiptOpensReview() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-inbox", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        let amount = app.textFields["review.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 60), "Gelen kutusundaki fiş onaya gelmedi")
        XCTAssertEqual(amount.value as? String, "1.249,90")
        XCTAssertEqual(app.textFields["review.merchant"].value as? String, "Çınar Market")

        app.buttons["Vazgeç"].tap()
        XCTAssertTrue(amount.waitForNonExistence(timeout: 15))
        // Tekrar öne gelince aynı dosya yeniden açılmamalı.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertFalse(amount.waitForExistence(timeout: 4), "Onaylanan/vazgeçilen paylaşım tekrar gösterildi")
    }

    /// Hesap hareketi ekranı: toplam satırı işlem sayılmaz, tarihler kaymaz, satır düzenlenip kaydedilir.
    @MainActor
    func testActivityRowsCanBeEdited() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-activity", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        let save = app.buttons["review.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 30), "Hareketler açılmadı")
        XCTAssertEqual(save.label, "Ekle (3)", "Bölüm toplamı işlem sayılmış ya da hareket kaçmış")
        shot(app, "hareketler")
        let first = app.buttons["review.row.0"]
        XCTAssertTrue(first.label.contains("28 Kas"), first.label)
        XCTAssertTrue(app.buttons["review.row.2"].label.contains("26 Kas"), app.buttons["review.row.2"].label)

        first.tap()
        let amount = app.textFields["row.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.value as? String, "42,00")
        shot(app, "hareket-duzenle")
        // Alan sağa yaslı: imleç sona düşsün diye sağ kenara dokunulur.
        amount.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "55")
        app.buttons["keyboard.done"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("55,00"), first.label)

        app.buttons["Görüntü"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Görüntü"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot(app, "buyuk-gorsel")
        app.buttons["Bitti"].firstMatch.tap()

        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        app.tabBars.buttons["İşlemler"].tap()
        let saved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "₺55,00")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        shot(app, "islemler")
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
