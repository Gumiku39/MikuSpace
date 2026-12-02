import XCTest

final class HomeFlowTests: XCTestCase {
    @MainActor
    func testCreateAndCompleteTodoAcrossRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.buttons["全部待办"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["重要倒计时"].exists)
        XCTAssertTrue(app.buttons["扫账单"].exists)
        let name = "Task-" + String(UUID().uuidString.prefix(6))
        app.buttons["新增"].tap()
        app.buttons["新建待办"].tap()
        let field = app.textFields["todo-title"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(name)
        app.buttons["保存"].tap()
        let toggle = app.buttons["todo-toggle-" + name]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(toggle.waitForExistence(timeout: 8))
        toggle.tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
    }
}
