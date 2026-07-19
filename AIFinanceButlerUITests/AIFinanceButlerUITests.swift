import XCTest

final class AIFinanceButlerUITests: XCTestCase {
    func testExampleSentenceCreatesExpense() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()

        let input = app.textFields["AI 记账输入"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("我刚才好利来买了两个熔浆蛋糕花了46")
        app.buttons["发送"].tap()

        XCTAssertTrue(app.staticTexts["好利来熔浆蛋糕"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["已记账"].exists)
        XCTAssertTrue(app.buttons["完成本次 AI 操作"].exists)
        XCTAssertTrue(app.buttons["撤销本次 AI 操作"].exists)

        app.buttons["撤销本次 AI 操作"].tap()
        XCTAssertTrue(app.staticTexts["已撤销"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["恢复刚撤销的 AI 操作"].exists)
        app.buttons["恢复刚撤销的 AI 操作"].tap()
        XCTAssertTrue(app.staticTexts["已恢复"].waitForExistence(timeout: 3))
        app.buttons["完成本次 AI 操作"].tap()
        XCTAssertFalse(app.staticTexts["已恢复"].exists)
    }

    func testAnalyticsMonthTitleOpensAllMonths() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestTab", "analytics"]
        app.launch()

        let monthButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '选择月份'")).firstMatch
        XCTAssertTrue(monthButton.waitForExistence(timeout: 5))
        monthButton.tap()
        let january = app.buttons.matching(NSPredicate(format: "label ENDSWITH '年1月'")).firstMatch
        let december = app.buttons.matching(NSPredicate(format: "label ENDSWITH '年12月'")).firstMatch
        XCTAssertTrue(january.waitForExistence(timeout: 3))
        XCTAssertTrue(december.exists)
    }

    func testWholeComposerRespondsAndScrollingDismissesKeyboard() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestDemoData"]
        app.launch()

        let input = app.textFields["AI 记账输入"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        let ledgerContent = app.staticTexts["本月支出"]
        XCTAssertTrue(ledgerContent.exists)
        ledgerContent.swipeUp()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
    }

    func testSettingsShowsStorageUsageAndRawResponseCleanup() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestTab", "settings"]
        app.launch()

        XCTAssertTrue(app.staticTexts["本地数据与缓存"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["API 原始返回"].exists)
        XCTAssertTrue(app.buttons["清除 API 原始返回"].exists)
    }

    func testTransactionCanRevealDeleteActionBySwipingLeft() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-uiTestDemoData"]
        app.launch()

        let transaction = app.staticTexts["午饭"]
        XCTAssertTrue(transaction.waitForExistence(timeout: 5))
        transaction.swipeLeft()

        let delete = app.buttons["删除明细：午饭"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        XCTAssertTrue(transaction.waitForNonExistence(timeout: 3))
    }

    func testAIResultCardCanBeDismissedWithSwipe() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTesting"]
        app.launch()

        let input = app.textFields["AI 记账输入"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("午饭32")
        app.buttons["发送"].tap()

        let status = app.staticTexts["已记账"]
        XCTAssertTrue(status.waitForExistence(timeout: 8))
        let dragStart = status.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let dragEnd = dragStart.withOffset(CGVector(dx: 0, dy: 120))
        dragStart.press(forDuration: 0.05, thenDragTo: dragEnd)
        XCTAssertTrue(status.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.buttons["撤销本次 AI 操作"].exists)
    }
}
