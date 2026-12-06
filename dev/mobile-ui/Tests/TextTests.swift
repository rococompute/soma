import XCTest

final class TextTests: XCTestCase {
    func testRuntimeInputUpdatesModelAndView() {
        let app = XCUIApplication(bundleIdentifier: "org.soma.mobile-text")
        app.launch()
        XCTAssertTrue(app.staticTexts["Enter your name"].waitForExistence(timeout: 5))
        let field = app.textFields["Name"]
        field.tap()
        let input = "soma" + UUID().uuidString.prefix(8).lowercased()
        field.typeText(input)
        XCTAssertTrue(app.staticTexts["Hello, " + input].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, input)
        field.typeText(XCUIKeyboardKey.delete.rawValue + "7")
        let edited = String(input.dropLast()) + "7"
        XCTAssertTrue(app.staticTexts["Hello, " + edited].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, edited)
    }
}
