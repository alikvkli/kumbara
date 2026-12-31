import XCTest

/// Alım/satım ve piyasa sayfalarının yerleşimi: seçim başlık menüsünde, tutarlar gruplu, klavyede Bitti, "Varlık" satırı tek satır yüksekliğinde,
/// bilinen varlıklar önce.
final class TradeUITests: XCTestCase {
    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-ui-testing", "-demo-data", "-AppleLanguages", "(tr)", "-AppleLocale", "tr_TR"]
        app.launch()
        return app
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Başlık menüsünü ("Alım ⌄") açar.
    @MainActor
    private func openMenu(_ title: String, _ app: XCUIApplication) {
        let button = app.navigationBars.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(title) başlık menüsü yok")
        button.tap()
        Thread.sleep(forTimeInterval: 1)
    }

    /// Değerin yerleşmesini bekler (erişilebilirlik değeri tuştan biraz sonra güncellenir).
    @MainActor
    private func expectValue(_ value: String, _ field: XCUIElement) {
        let reached = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: field)], timeout: 4)
        XCTAssertEqual(reached, .completed, "Beklenen \(value), görünen \(String(describing: field.value))")
    }

    /// Hızlı ekleme: tutar yazarken ayrılır, "Bitti" klavyeyi kapatır.
    @MainActor
    func testQuickAddFormatsAndDismissesKeyboard() throws {
        let app = launch()
        let add = app.buttons["Yeni işlem"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        let amount = app.textFields["editor.amount"]
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "hasKeyboardFocus == true"), evaluatedWith: amount)
        waitForExpectations(timeout: 5)
        app.typeText("1234567,89")
        expectValue("1.234.567,89", amount)
        shot(app, "hizli-klavye")
        // Hızlı yazımda hiçbir rakam kaybolmamalı ya da yer değiştirmemeli.
        for _ in 0..<4 {
            app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 14))
            app.typeText("9876543210,12")
            expectValue("9.876.543.210,12", amount)
        }
        app.buttons["keyboard.done"].firstMatch.tap()
        expectUnfocused(amount)
    }

    /// Yazılım klavyesi gizli olabildiğinden (bağlı fiziksel klavye) odağa bakılır.
    @MainActor
    private func expectUnfocused(_ field: XCUIElement) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == false"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "Bitti klavyeyi kapatmadı")
    }

    /// Alan açılışta kendiliğinden odaklanınca da "Bitti" görünmeli.
    @MainActor
    func testDoneAppearsWhenFocusedOnOpen() throws {
        let app = launch()
        let tab = app.tabBars.buttons["Birikim"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let gram = app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Gram altın")).firstMatch
        for _ in 0..<6 where !(gram.exists && gram.isHittable && gram.frame.maxY < app.frame.maxY - 150) { app.swipeUp(velocity: .slow) }
        gram.tap()
        app.buttons["Alım/satım ekle"].firstMatch.tap()
        let quantity = app.textFields["trade.quantity"].firstMatch
        XCTAssertTrue(quantity.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "hasKeyboardFocus == true"), evaluatedWith: quantity)
        waitForExpectations(timeout: 5)
        shot(app, "odakli-acilis")
        XCTAssertTrue(app.buttons["keyboard.done"].firstMatch.waitForExistence(timeout: 3), "Açılışta odaklanınca Bitti yok")
        app.buttons["keyboard.done"].firstMatch.tap()
        expectUnfocused(quantity)
    }

    @MainActor
    func testTradeEditorLayout() throws {
        let app = launch()
        let tab = app.tabBars.buttons["Birikim"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        Thread.sleep(forTimeInterval: 2)
        app.swipeUp(velocity: .slow)
        shot(app, "birikim")
        app.swipeDown()
        app.buttons["Alım/satım ekle"].firstMatch.tap()

        let bar = app.navigationBars.containing(.button, identifier: "Kaydet").firstMatch
        openMenu("Alım", app)
        shot(app, "alim-menu")
        app.buttons["Sattım"].firstMatch.tap()
        openMenu("Satım", app)
        app.buttons["Aldım"].firstMatch.tap()

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Varlık")).firstMatch
        row.tap()
        let gram = app.buttons["Gram altın"].firstMatch
        let byPrefix = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Gram altın")).firstMatch
        XCTAssertTrue(gram.exists || byPrefix.waitForExistence(timeout: 5))
        shot(app, "varlik")
        app.swipeUp()
        shot(app, "varlik-doviz")
        app.swipeDown()
        (gram.exists ? gram : byPrefix).tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        shot(app, "alim")
        let quantity = app.textFields["trade.quantity"].firstMatch
        quantity.tap()
        app.typeText("41114,5")
        expectValue("41.114,5", quantity)
        shot(app, "alim-klavye")
        // Ortada düzenleme: imleç yerinde kalmalı (dört silme → "411", ardından 99 → "41.199").
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4)) // ,5 ve 14
        app.typeText("99")
        expectValue("41.199", quantity)
        app.buttons["keyboard.done"].firstMatch.tap()
        expectUnfocused(quantity)
        XCTAssertLessThan(row.frame.height, 80, "Varlık satırı gereksiz yüksek")
    }

    @MainActor
    func testMarketLayout() throws {
        let app = launch()
        let tab = app.tabBars.buttons["Birikim"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Piyasa fiyatları"].exists, "Piyasa satırı yalnız Birikim'de olmalı")
        tab.tap()
        let ticker = app.buttons["Piyasa fiyatları"].firstMatch
        XCTAssertTrue(ticker.waitForExistence(timeout: 15))
        ticker.tap()
        // Seçim kalıcıdır; önceki koşudan Döviz kalmış olabilir.
        if app.navigationBars["Döviz"].waitForExistence(timeout: 3) {
            openMenu("Döviz", app)
            app.buttons["Altın"].firstMatch.tap()
        }
        openMenu("Altın", app)
        shot(app, "piyasa-menu")
        app.buttons["Döviz"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Döviz"].waitForExistence(timeout: 5))
        shot(app, "doviz")
    }

    /// Plan ve hedef, alım ekranıyla aynı tam varlık listesini kullanır.
    @MainActor
    func testPlanUsesFullAssetList() throws {
        let app = launch()
        let tab = app.tabBars.buttons["Birikim"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let add = app.buttons["Plan ekle"].firstMatch
        for _ in 0..<8 where !(add.exists && add.isHittable && add.frame.maxY < app.frame.maxY - 150) { app.swipeUp(velocity: .slow) }
        Thread.sleep(forTimeInterval: 1.5)  // kaydırma dursun; yoksa dokunuş kaydırmayı durdurur
        add.tap()
        let field = app.buttons["asset.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.navigationBars["Varlık"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 4)
        shot(app, "plan-varlik")
        let bitcoin = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bitcoin")).firstMatch
        for _ in 0..<5 where !(bitcoin.exists && bitcoin.isHittable) { app.swipeUp() }
        bitcoin.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(field.label.contains("Bitcoin"), field.label)
        app.textFields["plan.value"].tap()
        app.typeText("0,01")
        shot(app, "plan")
        app.buttons["Kaydet"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Bitcoin")).firstMatch
            .waitForExistence(timeout: 5))
    }

    /// Birikim'de grafiğin üstünden yavaş sürüklemek listeyi kaydırır; ayrıntı aralık ve karşılaştırmayı gösterir.
    @MainActor
    func testPortfolioChartScrollsAndOpensPerformance() throws {
        let app = launch()
        let tab = app.tabBars.buttons["Birikim"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let chart = app.buttons["portfolio.performance"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 2)
        let before = chart.frame.minY
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(!chart.exists || chart.frame.minY < before - 50, "Grafiğin üstünden sürükleyince liste kaymadı")

        app.swipeDown()
        Thread.sleep(forTimeInterval: 1.5)
        chart.tap()
        XCTAssertTrue(app.navigationBars["Gelişim"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.segmentedControls.buttons["1Y"].waitForExistence(timeout: 5))
        shot(app, "gelisim")
    }
}
