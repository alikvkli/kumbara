import XCTest

/// Başlarken › "iCloud'dan devam et" (specs/06 §10, specs/09 §1.3). UI testlerinde iCloud'a bağlanılmaz;
/// depo değişimi bellek içi yeni bir depoyla sınanır ve sonuç "kayıt bulunamadı"dır.
final class SetupUITests: XCTestCase {
    @MainActor
    func testContinueFromICloudThenNewSetup() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-show-setup", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        let restore = app.buttons["setup.icloud"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 15), "iCloud'dan devam et görünmüyor")
        restore.tap()

        let setUp = app.buttons["setup.new"].firstMatch
        XCTAssertTrue(setUp.waitForExistence(timeout: 10), "Kayıt bulunamadı ekranı açılmadı")
        setUp.tap()

        // Depo değiştikten sonra kurulum yeni depoya yazar ve ana ekran onu gösterir.
        let bank = app.switches["Banka hesabım var"].firstMatch
        XCTAssertTrue(bank.waitForExistence(timeout: 5))
        bank.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields["Hesap adı"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["setup.start"].tap()

        XCTAssertTrue(app.tabBars.buttons["Özet"].waitForExistence(timeout: 10))
        app.buttons["Ayarlar"].firstMatch.tap()
        let accounts = app.buttons["Hesaplar"].firstMatch
        XCTAssertTrue(accounts.waitForExistence(timeout: 5))
        accounts.tap()
        XCTAssertTrue(app.staticTexts["Banka"].firstMatch.waitForExistence(timeout: 5), "Kurulan hesap yeni depoda yok")
    }

    /// iCloud doluyken Özet'teki uyarı yedek alma ekranına götürür (specs/09 §1.4).
    @MainActor
    func testFullICloudWarningLeadsToBackup() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-demo-icloud-full", "-sync.problemSeen", "",
                                "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()

        let warning = app.buttons["summary.syncProblem"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 15), "iCloud dolu uyarısı Özet'te yok")
        warning.tap()
        let backup = app.buttons["icloud.backup"].firstMatch
        XCTAssertTrue(backup.waitForExistence(timeout: 5))
        backup.tap()
        XCTAssertTrue(app.buttons["Tam yedek al"].waitForExistence(timeout: 5))
    }
}
