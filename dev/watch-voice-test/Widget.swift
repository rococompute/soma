import XCTest

/// Mobile.VoiceInput on the navigated "Talk" screen of widget.soma. The app
/// is built with a three-second recording limit; check.sh sets the stand-in
/// endpoint's mode and counts the recordings it received.
final class Widget: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: ProcessInfo.processInfo.environment["SOMA_TEST_HOST"]!)
        app.launch()
    }

    override func tearDown() { app.terminate() }

    private var mic: XCUIElement { app.buttons["voice-input"] }

    private func readout(_ prefix: String) -> String {
        let text = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", prefix + " ")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10), prefix)
        return text.label
    }

    private func wait(_ prefix: String, _ expected: String, timeout: TimeInterval = 20) {
        let text = app.staticTexts[prefix + " " + expected]
        XCTAssertTrue(text.waitForExistence(timeout: timeout), "\(prefix): \(readout(prefix))")
    }

    private func waitLabel(_ label: String, timeout: TimeInterval = 10) {
        let deadline = Date().addingTimeInterval(timeout)
        while mic.label != label && Date() < deadline { usleep(100_000) }
        XCTAssertEqual(mic.label, label)
    }

    private func openTalk() {
        app.buttons["Talk"].tap()
        XCTAssertTrue(mic.waitForExistence(timeout: 10))
        XCTAssertEqual(mic.label, "Start listening")
    }

    /// Start a recording and return once capture has started.
    private func listen() {
        mic.tap()
        waitLabel("Stop and send")
    }

    func testTwoWay() {
        for expected in ["Fourth planet", "Agent failed: target stopped", "Transcription failed: no speech"] {
            listen()
            sleep(1)
            mic.tap()
            XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 20), expected)
            if expected == "Fourth planet" { XCTAssertTrue(app.staticTexts["Mars"].exists) }
            if expected.hasPrefix("Agent") { XCTAssertTrue(app.staticTexts["Venus"].exists) }
        }
    }

    func testTranscript() {
        openTalk()
        listen()
        sleep(1)
        mic.tap()
        wait("Status", "Heard")
        wait("Log", "test;")
        waitLabel("Start listening")
    }

    func testRapidTaps() {
        openTalk()
        listen()
        sleep(1)
        mic.tap()
        waitLabel("Sending")
        for _ in 0..<4 { mic.tap() }
        wait("Status", "Heard")
        XCTAssertEqual(readout("Log"), "Log test;")
        waitLabel("Start listening")
    }

    /// The second tap lands just before, at and just after the limit.
    func testLimit() {
        openTalk()
        var expected = ""
        for offset in [2.6, 2.9, 3.2] {
            listen()
            Thread.sleep(forTimeInterval: offset)
            mic.tap()
            expected += "test;"
            wait("Log", expected)
            waitLabel("Start listening")
            sleep(1)
            XCTAssertEqual(readout("Log"), "Log " + expected)
        }
    }

    /// Reaching the limit without a second tap sends once.
    func testLimitAlone() {
        openTalk()
        listen()
        wait("Log", "test;", timeout: 20)
        waitLabel("Start listening")
    }

    /// Leaving the screen sends what was recorded.
    func testLeave() {
        openTalk()
        listen()
        sleep(1)
        app.navigationBars.buttons.firstMatch.tap()
        wait("Status", "Heard")
        wait("Log", "test;")
    }

    private func failure(_ status: String) {
        openTalk()
        listen()
        sleep(1)
        mic.tap()
        let text = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Status Failed: ")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 30), readout("Status"))
        XCTAssertTrue(text.label.contains(status), text.label)
        XCTAssertEqual(readout("Log"), "Log ")
        waitLabel("Start listening")
    }

    func testRefused() { failure("RPC mode") }
    func testDown() { failure("reach the voice endpoint") }

    func testDenied() {
        openTalk()
        for _ in 0..<2 {
            mic.tap()
            wait("Status", "Denied")
            waitLabel("Start listening")
        }
        XCTAssertEqual(readout("Log"), "Log ")
    }
}
