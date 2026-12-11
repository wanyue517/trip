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
}
