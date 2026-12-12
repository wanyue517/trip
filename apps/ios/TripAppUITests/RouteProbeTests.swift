import XCTest

final class RouteProbeTests: XCTestCase {
    @MainActor
    func testHomeMicrophoneStartsPermissionFlowInPlace() {
        let app = XCUIApplication()
        app.launchArguments = ["--speech-authorization-queue-fixture"]
        app.launch()
        let microphone = app.descendants(matching: .any).matching(identifier: "home-hold-to-talk").firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: 8))
        microphone.press(forDuration: 0.6)
        XCTAssertTrue(app.staticTexts["语音识别权限未开启，可以继续输入文字。"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars["录音与转写"].exists)
    }

    @MainActor
    func testHomeAndPlanningLeadToAccountWithoutSampleRoutes() {
        let app = XCUIApplication()
        app.launchEnvironment["TRIP_AUTH_FIXTURE_ID"] = UUID().uuidString
        app.launch()

        XCTAssertTrue(app.staticTexts["home-trip-question"].waitForExistence(timeout: 8))
        let login = app.buttons["登录后生成路线"]
        if !login.isHittable { app.swipeUp() }
        XCTAssertTrue(login.exists)
        XCTAssertFalse(app.buttons["查看示例节点"].exists)
        addScreenshot("W03-首页")
        app.buttons["行程"].tap()
        XCTAssertTrue(app.staticTexts["登录后查看保存的行程"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["查看示例节点"].exists)
        app.buttons["账号与登录"].tap()
        XCTAssertTrue(app.textFields["账号名称"].waitForExistence(timeout: 5))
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
    func testStartingRecordingHandlesOffMainSpeechAuthorizationWithoutExiting() {
        let app = XCUIApplication()
        app.launchArguments = ["--speech-authorization-queue-fixture"]
        app.launch()

        openDiagnostics(app)
        app.buttons["录音与转写"].tap()
        let start = app.buttons["开始录音"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()

        let denied = app.staticTexts["语音识别权限未开启，可以继续输入文字。"]
        XCTAssertTrue(denied.waitForExistence(timeout: 8))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(app.textViews["speech-input-draft"].exists)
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
        XCTAssertEqual(version.label, "数据库版本 009")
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
