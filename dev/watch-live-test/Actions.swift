import XCTest

final class Actions: XCTestCase {
    private func host() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["SOMA_TEST_HOST"]!)
        app.launch()
        XCTAssertTrue(app.staticTexts["Ready"].waitForExistence(timeout: 10))
        return app
    }

    func testUnchanged() {
        let app = host()
        app.buttons["Summary only"].tap()
        XCTAssertTrue(app.staticTexts["Ready"].exists)
        app.terminate()
    }

    func testAdvance() {
        let app = host()
        app.buttons["Advance"].tap()
        XCTAssertTrue(app.staticTexts["Ready!"].exists)
        app.terminate()
    }

    func testFallback() {
        let app = host()
        app.buttons["Advance"].tap()
        app.buttons["Summary only"].tap()
        XCTAssertTrue(app.staticTexts["Ready!"].exists)
        app.terminate()
    }
}
