import XCTest

final class AccountFlowTests: XCTestCase {
    @MainActor
    func testInvitationRegistrationRestoresFromKeychainAndSignsOut() {
        let app = XCUIApplication()
        app.launchEnvironment["TRIP_AUTH_FIXTURE_ID"] = UUID().uuidString
        app.launch()

        openAccount(app, title: "账号与登录")
        app.buttons["受邀注册"].tap()
        let username = app.textFields["账号名"]
        let invitation = app.textFields["邀请码"]
        let password = app.secureTextFields["密码"]
        enter("traveler", in: username, app: app)
        XCTAssertEqual(username.value as? String, "traveler")
        enter("examplepass42", in: password, app: app)
        XCTAssertGreaterThanOrEqual((password.value as? String)?.count ?? 0, 10)
        enter("sampleinvite", in: invitation, app: app)
        XCTAssertEqual(invitation.value as? String, "sampleinvite")
        let register = app.buttons["注册并登录"]
        if !register.isHittable { app.swipeUp() }
        register.tap()

        let profile = app.staticTexts["account-profile-name"]
        guard profile.waitForExistence(timeout: 8) else {
            let error = app.staticTexts["account-error"]
            XCTFail(error.exists ? error.label : "The profile did not appear after registration.")
            return
        }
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
