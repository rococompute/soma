import XCTest

final class Voice: XCTestCase {
    private func host() -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["SOMA_TEST_HOST"]!)
        app.launch()
        let graph = app.descendants(matching: .any)["graph"]
        XCTAssertTrue(graph.waitForExistence(timeout: 20))
        return (app, graph)
    }

    private func talk(expecting text: String) {
        let (app, graph) = host()
        graph.press(forDuration: 4)
        let reply = app.descendants(matching: .any)["voice-reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 30))
        XCTAssertTrue(reply.label.contains(text), reply.label)
        reply.tap()
        XCTAssertTrue(reply.waitForNonExistence(timeout: 5))
        app.terminate()
    }

    func testReply() { talk(expecting: "Two threads are running.") }
    func testRefused() { talk(expecting: "RPC mode") }
    func testWrongCertificate() { talk(expecting: "certificate doesn't match") }

    func testShortPress() {
        let (app, graph) = host()
        graph.press(forDuration: 0.2)
        XCTAssertFalse(app.descendants(matching: .any)["voice-status"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["voice-reply"].exists)
        app.terminate()
    }
}
