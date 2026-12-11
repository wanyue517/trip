import XCTest

final class AccountFlowTests: XCTestCase {
    @MainActor
    func testInvitationRegistrationRestoresFromKeychainAndSignsOut() {
        let app = XCUIApplication()
        app.launchEnvironment["TRIP_AUTH_FIXTURE_ID"] = UUID().uuidString
        app.launch()

        openAccount(app, title: "账号与登录")
        app.buttons["受邀注册"].tap()
        enter("traveler", in: app.textFields["账号名"], app: app)
        enter("Test-password-42", in: app.secureTextFields["密码"], app: app)
        enter("sample-invite", in: app.textFields["邀请码"], app: app)
        let register = app.buttons["注册并登录"]
        if !register.isHittable { app.swipeUp() }
        register.tap()

        let profile = app.staticTexts["account-profile-name"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        XCTAssertEqual(profile.label, "测试旅客")

        app.terminate()
        app.launch()
        openAccount(app, title: "账号资料")
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        XCTAssertEqual(profile.label, "测试旅客")
        app.buttons["退出登录"].tap()
        XCTAssertTrue(app.textFields["账号名"].waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        openAccount(app, title: "账号与登录")
        XCTAssertTrue(app.textFields["账号名"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func openAccount(_ app: XCUIApplication, title: String) {
        let tab = app.buttons["我的"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let link = app.buttons[title]
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        link.tap()
    }

    @MainActor
    private func enter(_ text: String, in field: XCUIElement, app: XCUIApplication) {
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        if !field.isHittable { app.swipeUp() }
        field.tap()
        field.typeText(text)
    }
}
