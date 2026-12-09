import XCTest

final class Actions: XCTestCase {
    private func host() -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["SOMA_TEST_HOST"]!)
        app.launch()
        // Independent cases can inherit a valid saved destination. Use native
        // Back to establish the starting screen without changing preferences.
        for _ in 0..<2 where !app.buttons["Options"].exists {
            let back = app.navigationBars.buttons.firstMatch
            if back.waitForExistence(timeout: 2) { back.tap() }
        }
        XCTAssertTrue(app.buttons["Options"].waitForExistence(timeout: 10))
        return app
    }

    private func relaunch(_ app: XCUIApplication, expecting path: String) {
        app.terminate()
        app.launchArguments = ["--expect-saved-path", path]
        app.launch()
    }

    private func editAndReturnToRoot(_ app: XCUIApplication) {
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
    }

    func testNavigation() {
        let app = host()
        editAndReturnToRoot(app)
        app.terminate()
    }

    func testRootRestoration() {
        let app = host()
        editAndReturnToRoot(app)
        relaunch(app, expecting: "")
        XCTAssertTrue(app.buttons["Options"].waitForExistence(timeout: 5))
        app.terminate()
    }

    func testRestoration() {
        let app = host()
        app.buttons["Options"].tap()
        app.buttons["Edit"].tap()
        XCTAssertTrue(app.staticTexts["Edit value"].waitForExistence(timeout: 5))
        relaunch(app, expecting: "options=status/editor=value")
        XCTAssertTrue(app.staticTexts["Edit value"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 5))
        relaunch(app, expecting: "options=status")
        XCTAssertTrue(app.staticTexts["status"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Options"].waitForExistence(timeout: 5))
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
