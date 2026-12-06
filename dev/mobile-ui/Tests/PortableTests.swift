import XCTest

final class PortableTests: XCTestCase {
    func testAccessibleInventoryNavigation() {
        let app = XCUIApplication(bundleIdentifier: "org.soma.mobile-portable")
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
                               "-AppleLanguages", "(ar)", "-AppleTextDirection", "YES",
                               "-NSForceRightToLeftWritingDirection", "YES"]
        app.launch()
        let field = app.textFields["Item name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Enter an item name"].exists)
        field.tap()
        field.typeText("runtime\n")
        XCTAssertFalse(app.staticTexts["Enter an item name"].exists)
        let add = app.buttons["Add item"]
        if !add.isHittable { app.swipeUp() }
        add.tap()
        let row = app.staticTexts["runtime"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let link = app.buttons["Details"].firstMatch
        if !link.isHittable { app.swipeUp() }
        link.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Add item"].waitForExistence(timeout: 5))
    }
}
