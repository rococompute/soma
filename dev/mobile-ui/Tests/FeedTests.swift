import Network
import XCTest

/// Serve real HTTP entirely within the simulator. Each request gets its
/// own marker so the UI test can distinguish two independently added rows.
private final class FeedFixture {
    let listener: NWListener
    private let firstReceived: XCTestExpectation
    private var pending: (() -> Void)?
    let queue = DispatchQueue(label: "mobile.http.fixture")
    let marker = UUID().uuidString
    private var count = 0

    init(ready: XCTestExpectation, firstReceived: XCTestExpectation) throws {
        self.firstReceived = firstReceived
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, error in
                guard error == nil else { connection.cancel(); return }
                self.count += 1
                let code = self.count == 3 ? "503 Unavailable" : "200 OK"
                let body = "\(self.marker)-\(self.count)"
                let response = "HTTP/1.1 \(code)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                let send = { connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() }) }
                if self.count == 1 {
                    self.pending = send
                    self.firstReceived.fulfill()
                } else {
                    send()
                }
            }
        }
        listener.start(queue: queue)
    }

    func releaseFirstResponse() {
        queue.async {
            self.pending?()
            self.pending = nil
        }
    }
}

final class FeedTests: XCTestCase {
    func testFetchListAndRelaunch() throws {
        let ready = expectation(description: "HTTP fixture is listening")
        let received = expectation(description: "first request pending")
        let fixture = try FeedFixture(ready: ready, firstReceived: received)
        defer { fixture.listener.cancel() }
        wait(for: [ready], timeout: 5)
        let port = try XCTUnwrap(fixture.listener.port)
        let url = "http://127.0.0.1:\(port)/feed"
        let app = XCUIApplication(bundleIdentifier: "org.soma.mobile-feed")
        app.launch()
        app.buttons["Clear"].tap()
        let field = app.textFields["URL"]
        field.tap()
        if let old = field.value as? String, old != "URL" && !old.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(url)
        XCTAssertEqual(field.value as? String, url)
        for i in 1...2 {
            app.buttons["Fetch"].tap()
            if i == 1 {
                wait(for: [received], timeout: 5)
                field.tap()
                field.typeText("2")
                fixture.releaseFirstResponse()
            }
            XCTAssertTrue(app.staticTexts["Response: \(fixture.marker)-\(i)"].waitForExistence(timeout: 8))
        }
        app.buttons["Fetch"].tap()
        XCTAssertTrue(app.staticTexts["Request failed: HTTP 503"].waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertEqual(field.value as? String, url + "2")
        XCTAssertTrue(app.staticTexts["Request failed: HTTP 503"].exists)
        for i in 1...2 {
            XCTAssertTrue(app.staticTexts["Response: \(fixture.marker)-\(i)"].exists)
        }
        app.buttons["Clear"].tap()
        app.terminate()
        app.launch()
        XCTAssertFalse(app.staticTexts["Response: \(fixture.marker)-1"].exists)
        XCTAssertFalse(app.staticTexts["Response: \(fixture.marker)-2"].exists)
    }
}
