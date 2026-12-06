import XCTest

final class CatalogTests: XCTestCase {
    func testDeniedCamera() throws {
        guard ProcessInfo.processInfo.environment["CATALOG_DENIED_CAMERA"] == "1" else {
            throw XCTSkip("Requires camera permission revoked for this test")
        }
        let app = XCUIApplication(bundleIdentifier: "org.soma.mobile-catalog")
        app.launch()
        app.buttons["Photograph"].tap()
        XCTAssertTrue(app.staticTexts["Camera denied"].waitForExistence(timeout: 5))
    }

    func testStartStopWithControlledInput() throws {
        guard ProcessInfo.processInfo.environment["CATALOG_TEST_RECORDING"] == "1" else {
            throw XCTSkip("Run with permission and a controlled microphone input")
        }
        let app = XCUIApplication(bundleIdentifier: "org.soma.mobile-catalog")
        app.launch()
        app.buttons["Record"].tap()
        let stop = app.buttons["Stop"]
        let enabled = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: stop)
        wait(for: [enabled], timeout: 8)
        stop.tap()
        XCTAssertTrue(app.staticTexts["Audio ready"].waitForExistence(timeout: 5))
    }

    func testCatalogRequestsAndMedia() throws {
        guard let endpoint = ProcessInfo.processInfo.environment["CATALOG_URL"] else {
            throw XCTSkip("Set TEST_RUNNER_CATALOG_URL to the catalog fixture URL")
        }
        let app = XCUIApplication(bundleIdentifier: "org.soma.mobile-catalog")
        continueAfterFailure = false
        app.launch()
        func enter(_ label: String, _ value: String) {
            let field = app.textFields[label]
            field.tap()
            if let old = field.value as? String, old != label && !old.isEmpty {
                field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            }
            field.typeText(value + "\n")
            XCTAssertEqual(field.value as? String, value)
        }
        let item = "catalog-" + UUID().uuidString
        enter("Backend URL", endpoint)
        enter("Item", item)
        app.buttons["Submit item"].tap()
        XCTAssertTrue(app.staticTexts["Accepted: stored text/plain (\(item.utf8.count) bytes)"].waitForExistence(timeout: 12))
        app.buttons["Photograph"].tap()
        if app.buttons["Cancel"].waitForExistence(timeout: 4) {
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.staticTexts["Photo cancelled"].waitForExistence(timeout: 4))
        } else {
            XCTAssertTrue(app.staticTexts["Failed: Camera unavailable"].exists)
        }
        app.buttons["Record"].tap()
        XCTAssertTrue(app.staticTexts["Microphone denied"].waitForExistence(timeout: 5))
        enter("Backend URL", endpoint + "/missing")
        app.buttons["Submit item"].tap()
        XCTAssertTrue(app.staticTexts["Failed: HTTP 404"].waitForExistence(timeout: 8))
    }
}
