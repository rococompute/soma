import XCTest
final class CounterTests: XCTestCase {
    func testCounter() {
        let app = XCUIApplication(bundleIdentifier: "org.soma.mobile-counter")
        app.launch()
        XCTAssertTrue(app.staticTexts["0"].waitForExistence(timeout: 10))
        for expected in ["1", "2", "3", "3"] {
            app.buttons["Add one"].tap()
            XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 3))
        }
        app.buttons["Reset"].tap()
        XCTAssertTrue(app.staticTexts["0"].waitForExistence(timeout: 3))
    }
}
