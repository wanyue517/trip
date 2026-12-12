import XCTest

final class AccountFlowTests: XCTestCase {
    @MainActor
    func testInvitationRegistrationRestoresFromKeychainAndSignsOut() {
        let app = XCUIApplication()
        app.launchEnvironment["TRIP_AUTH_FIXTURE_ID"] = UUID().uuidString
        app.launch()

        guard registerFixture(in: app) else { return }
        let profile = app.staticTexts["account-profile-name"]
        XCTAssertEqual(profile.label, "测试旅客")

        app.terminate()
        app.launch()
        openAccount(app, title: "账号资料")
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        XCTAssertEqual(profile.label, "测试旅客")
        verifyTravelPreferences(in: app)
        app.buttons["退出登录"].tap()
        XCTAssertTrue(app.textFields["账号名称"].waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        openAccount(app, title: "账号与登录")
        XCTAssertTrue(app.textFields["账号名称"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testSpeechTextCanReturnToConversationWithoutSending() {
        let app = XCUIApplication()
        app.launchEnvironment["TRIP_AUTH_FIXTURE_ID"] = UUID().uuidString
        app.launch()
        guard registerFixture(in: app) else { return }
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["行程"].tap()
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "周末旅行测试")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        item.tap()

        let voice = app.buttons["语音输入"]
        let send = app.buttons["发送消息"]
        XCTAssertTrue(voice.waitForExistence(timeout: 8))
        XCTAssertFalse(send.isEnabled)
        if !voice.isHittable { app.swipeUp() }
        voice.tap()
        let speechText = app.textViews["speech-input-draft"]
        enter("D", in: speechText, app: app)
        let useText = app.buttons["使用这段文字"]
        if !useText.isHittable { app.swipeUp() }
        useText.tap()

        XCTAssertTrue(send.waitForExistence(timeout: 8))
        XCTAssertTrue(send.isEnabled)
        XCTAssertTrue(app.staticTexts["还没有历史消息"].waitForExistence(timeout: 8))
        if !voice.isHittable { app.swipeUp() }
        voice.tap()
        XCTAssertTrue(speechText.waitForExistence(timeout: 8))
        XCTAssertEqual(speechText.value as? String, "D")
        enter("E", in: speechText, app: app)
        XCTAssertNotEqual(speechText.value as? String, "D")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(voice.waitForExistence(timeout: 8))
        if !voice.isHittable { app.swipeUp() }
        voice.tap()
        XCTAssertTrue(speechText.waitForExistence(timeout: 8))
        XCTAssertEqual(speechText.value as? String, "D")
    }

    @MainActor
    func testHomeSendingUsesConversationDirectly() {
        let app = XCUIApplication()
        app.launchEnvironment["TRIP_AUTH_FIXTURE_ID"] = UUID().uuidString
        app.launch()
        guard registerFixture(in: app) else { return }
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["首页"].tap()

        let prompt = app.descendants(matching: .any).matching(identifier: "planner-home-prompt").firstMatch
        enter("Chengdu", in: prompt, app: app)
        let generate = app.buttons["生成旅行路线"]
        XCTAssertTrue(generate.isEnabled)
        generate.tap()
        XCTAssertTrue(app.buttons["发送消息"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.navigationBars["旅行草稿"].exists)
    }

    @MainActor
    private func registerFixture(in app: XCUIApplication) -> Bool {
        openAccount(app, title: "账号与登录")
        app.buttons["邀请码激活"].tap()
        let username = app.textFields["账号名称"]
        let invitation = app.textFields["邀请码"]
        let password = app.secureTextFields["访问密码"]
        enter("traveler", in: username, app: app)
        XCTAssertEqual(username.value as? String, "traveler")
        XCTAssertTrue(password.exists)
        enter("sampleinvite", in: invitation, app: app)
        XCTAssertEqual(invitation.value as? String, "sampleinvite")
        let register = app.buttons["激活并进入轻旅"]
        for _ in 0..<3 where !register.isHittable { app.swipeUp() }
        XCTAssertTrue(register.isEnabled)
        XCTAssertTrue(register.isHittable)
        register.tap()

        let profile = app.staticTexts["account-profile-name"]
        if !profile.waitForExistence(timeout: 8) {
            let accountLink = app.buttons["账号资料"]
            if accountLink.isHittable { accountLink.tap() }
        }
        guard profile.waitForExistence(timeout: 4) else {
            let error = app.staticTexts["account-error"]
            let screen = app.navigationBars.firstMatch.identifier
            let buttons = app.buttons.allElementsBoundByIndex.map { "\($0.label):\($0.isEnabled)" }.joined(separator: ", ")
            XCTFail(error.exists ? error.label : "The profile did not appear after registration. Screen: \(screen). Buttons: \(buttons)")
            return false
        }
        return true
    }

    @MainActor
    private func verifyTravelPreferences(in app: XCUIApplication) {
        let link = app.buttons["旅行偏好"]
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        link.tap()
        let economy = app.buttons["省钱"]
        XCTAssertTrue(economy.waitForExistence(timeout: 8))
        XCTAssertFalse(economy.isSelected)
        economy.tap()

        let save = app.buttons["保存旅行偏好"]
        for _ in 0..<3 where !save.isHittable { app.swipeUp() }
        save.tap()
        let confirmation = app.staticTexts["旅行偏好已保存"]
        if !confirmation.isHittable { app.swipeUp() }
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))

        let back = app.navigationBars.buttons.firstMatch
        back.tap()
        link.tap()
        XCTAssertTrue(economy.waitForExistence(timeout: 8))
        XCTAssertTrue(economy.isSelected)
        back.tap()
    }

    @MainActor
    private func openAccount(_ app: XCUIApplication, title: String) {
        let tab = app.buttons["我的"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let link = app.buttons[title]
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        for _ in 0..<3 where !link.isHittable { app.swipeUp() }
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
