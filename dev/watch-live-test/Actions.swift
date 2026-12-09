import XCTest

final class Actions: XCTestCase {
    private func host() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["SOMA_TEST_HOST"]!)
        app.launch()
        XCTAssertTrue(app.staticTexts["Ready"].waitForExistence(timeout: 10))
        return app
    }

    func testNavigation() {
        let app = host()
        app.buttons["Options"].tap()
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.staticTexts["Edit value"].waitForExistence(timeout: 5))
        app.otherElements["Status"].tap()
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
        app.buttons["Invalid"].tap()
        XCTAssertEqual(app.otherElements["Status"].value as? String, "Edited")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Edited"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testRestoration() {
        let app = host()
        app.buttons["Options"].tap()
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.staticTexts["Edit value"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Edit value"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.terminate()
    }

    func testAsyncNavigation() {
        let app = host()
        app.buttons["Options"].tap()
        app.buttons["Load editor"].tap()
        XCTAssertTrue(app.staticTexts["Edit value"].waitForExistence(timeout: 10))
        app.buttons["Invalid"].tap()
        XCTAssertTrue(app.staticTexts["Edit value"].exists)
        app.buttons["Up"].tap()
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 10))
        app.buttons["Load editor"].tap()
        app.buttons["Finish"].tap()
        XCTAssertTrue(app.buttons["Options"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Loaded"].exists)
        app.terminate()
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
