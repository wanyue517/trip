import XCTest

final class RouteProbeTests: XCTestCase {
    @MainActor
    func testRouteSheetShowsFixtureNodes() {
        let app = XCUIApplication()
        app.launch()

        addScreenshot("W03-首页")
        let route = app.buttons["查看示例节点"]
        if !route.isHittable { app.swipeUp() }
        route.tap()
        XCTAssertTrue(app.staticTexts["成都"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["乐山"].exists)
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.buttons["查看示例节点"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSpeechProbeLetsUsersTypeBeforeGrantingPermissions() {
        let app = XCUIApplication()
        app.launch()

        openDiagnostics(app)
        app.buttons["录音与转写"].tap()
        let draft = app.textViews["speech-input-draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        for character in "Chengdu" {
            draft.typeText(String(character))
        }
        XCTAssertEqual(draft.value as? String, "Chengdu")
        XCTAssertTrue(app.buttons["开始录音"].exists)
    }

    @MainActor
    func testPhotoProbeOpensWithoutRequestingPhotoAccess() {
        let app = XCUIApplication()
        app.launch()

        openDiagnostics(app)
        app.buttons["照片元数据"].tap()
        XCTAssertTrue(app.buttons["选择照片"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["选择一张照片查看拍摄时间和位置。"].exists)
    }

    @MainActor
    func testFoundationStatusDecodesTheFixture() {
        let app = XCUIApplication()
        app.launchArguments = ["--foundation-fixture"]
        app.launch()

        XCTAssertFalse(app.staticTexts["本地存储暂时不可用，请重新打开应用。"].exists)
        openDiagnostics(app)
        app.buttons["接口验证"].tap()
        app.buttons["检查连接"].tap()
        let version = app.staticTexts["foundation-schema-version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertEqual(version.label, "数据库版本 008")
    }

    @MainActor
    func testHomeAndCatalogAtAccessibilityTextSize() {
        let app = XCUIApplication()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()

        XCTAssertTrue(app.staticTexts["home-trip-question"].waitForExistence(timeout: 8))
        addScreenshot("W03-首页-辅助功能大字")
        app.buttons["我的"].tap()
        app.buttons["组件目录"].tap()
        XCTAssertTrue(app.staticTexts["按钮与状态"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["提交行程"].isEnabled)
        addScreenshot("W03-组件目录-辅助功能大字")
    }

    @MainActor
    private func openDiagnostics(_ app: XCUIApplication) {
        app.buttons["我的"].tap()
        app.buttons["验证工具"].tap()
    }

    @MainActor
    private func addScreenshot(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
