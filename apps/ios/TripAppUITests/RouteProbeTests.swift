import XCTest

final class RouteProbeTests: XCTestCase {
    @MainActor
    func testRouteSheetShowsFixtureNodes() {
        let app = XCUIApplication()
        app.launch()

        app.buttons["查看示例节点"].tap()
        XCTAssertTrue(app.staticTexts["成都"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["乐山"].exists)
        app.buttons["关闭"].tap()
        XCTAssertTrue(app.buttons["查看示例节点"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSpeechProbeLetsUsersTypeBeforeGrantingPermissions() {
        let app = XCUIApplication()
        app.launch()

        app.buttons["录音与转写"].tap()
        let draft = app.textViews["speech-probe-draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        draft.typeText("Chengdu")
        XCTAssertEqual(draft.value as? String, "Chengdu")
        XCTAssertTrue(app.buttons["开始录音"].exists)
    }

    @MainActor
    func testPhotoProbeOpensWithoutRequestingPhotoAccess() {
        let app = XCUIApplication()
        app.launch()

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
        app.buttons["接口验证"].tap()
        app.buttons["检查连接"].tap()
        let version = app.staticTexts["foundation-schema-version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertEqual(version.label, "数据库版本 003")
    }
}
