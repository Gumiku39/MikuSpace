import XCTest

final class HomeFlowTests: XCTestCase {
    @MainActor
    func testCreateAndCompleteTodoAcrossRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        XCTAssertTrue(app.buttons["全部待办"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["重要倒计时"].exists)
        XCTAssertFalse(app.staticTexts["本月消费"].exists)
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

    @MainActor
    func testCountdownExpandsInPlaceAndHasNoSecondListButton() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let suffix = String(UUID().uuidString.prefix(5))
        let names = (1...3).map { "Event-\(suffix)-\($0)" }
        for name in names {
            let add = app.buttons["新增"]
            XCTAssertTrue(add.waitForExistence(timeout: 8))
            add.tap()
            app.buttons["新建倒计时"].tap()
            let field = app.textFields["countdown-title"]
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            field.tap()
            field.typeText(name)
            app.buttons["保存"].tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        }

        let expand = app.buttons["home-countdown-expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 8))
        expand.tap()
        for name in names {
            XCTAssertTrue(app.buttons["home-countdown-\(name)"].waitForExistence(timeout: 8))
        }
        XCTAssertFalse(app.buttons["全部倒计时"].exists)
    }

    @MainActor
    func testFootprintMapOpensFromHomeAndCanReturn() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        let entry = app.buttons["home-footprints"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(entry.frame.height, 200)
        entry.tap()
        let add = app.buttons["footprint-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["足迹地图"].exists)
        let search = app.buttons["footprint-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        let query = app.textFields["footprint-search-query"]
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        let submit = app.buttons["footprint-search-submit"]
        XCTAssertFalse(submit.isEnabled)
        query.tap()
        query.typeText("Qingdao")
        XCTAssertTrue(submit.isEnabled)
        app.navigationBars["搜索地址"].buttons["取消"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 8))

        add.tap()
        let save = app.buttons["footprint-save-pick"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["footprint-locate"].exists)
        search.tap()
        XCTAssertTrue(query.waitForExistence(timeout: 8))
        app.navigationBars["搜索地址"].buttons["取消"].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        app.buttons["footprint-cancel-pick"].tap()
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["位置已保存"].exists)

        add.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        XCTAssertTrue(app.staticTexts["位置已保存"].waitForExistence(timeout: 6))
        XCTAssertTrue(add.exists)

        app.buttons["返回首页"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 8))

        let marker = app.buttons.matching(identifier: "footprint-marker").firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 8))
        let detail = app.staticTexts["已保存的位置"]
        let origin = app.coordinate(withNormalizedOffset: .zero)
        func markerCenter() -> XCUICoordinate {
            origin.withOffset(CGVector(dx: marker.frame.midX - app.frame.minX,
                                       dy: marker.frame.midY - app.frame.minY))
        }
        let start = markerCenter()
        start.press(forDuration: 0.65)
        XCTAssertFalse(detail.exists)

        let originalX = marker.frame.midX
        start.press(forDuration: 0.65, thenDragTo: start.withOffset(CGVector(dx: 54, dy: 28)))
        XCTAssertFalse(detail.exists)
        XCTAssertTrue(app.staticTexts["位置已更新"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(marker.frame.midX, originalX + 20)

        markerCenter().tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 8))
        let colors = app.buttons["标记颜色"]
        XCTAssertTrue(colors.waitForExistence(timeout: 5))
        colors.tap()
        XCTAssertTrue(app.navigationBars["标记颜色"].waitForExistence(timeout: 5))
        app.navigationBars["标记颜色"].buttons["取消"].tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
    }
}
