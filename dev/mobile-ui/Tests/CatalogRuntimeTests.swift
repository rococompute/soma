#if SOMA_CATALOG_RUNTIME
import AVFoundation
import UIKit
import XCTest

final class CatalogRuntimeTests: XCTestCase {
    @MainActor func testCameraDelegateAndFileUpload() async throws {
        guard let endpoint = ProcessInfo.processInfo.environment["CATALOG_URL"] else {
            throw XCTSkip("Set TEST_RUNNER_CATALOG_URL")
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        var result: Result<String, Error>?
        var cancelled = false
        let camera = StillCamera(capture: { received in
            result = Result { try PhotoButton.save(received) }
        }, cancel: { cancelled = true })
        let delegate = camera.makeCoordinator()
        let picker = UIImagePickerController()
        delegate.imagePickerControllerDidCancel(picker)
        XCTAssertTrue(cancelled)
        XCTAssertNil(result)
        delegate.imagePickerController(picker, didFinishPickingMediaWithInfo: [.originalImage: image])
        let reference = try XCTUnwrap(result).get()
        let file = try MediaFiles.resolve(reference)
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = try Data(contentsOf: file)
        XCTAssertEqual(Array(bytes.prefix(2)), [0xff, 0xd8])
        XCTAssertThrowsError(try MediaFiles.resolve("../" + reference))
        let done = expectation(description: "file-backed POST completed")
        let store = Store()
        store.send(endpoint, payload: .file(reference), mime: "image/jpeg", operation: "photo", success: { response, state in
            XCTAssertEqual(store.status["photo"], "Completed")
            XCTAssertEqual(response, "stored image/jpeg (\(bytes.count) bytes)")
            done.fulfill()
            return state
        }, failure: { reason, state in
            XCTFail(reason)
            done.fulfill()
            return state
        })
        XCTAssertTrue(store.busy("photo"))
        store.send(endpoint, operation: "photo", success: { _, state in
            XCTFail("Duplicate activation reached the server"); return state
        }, failure: { _, state in
            XCTFail("Duplicate activation ran a callback"); return state
        })
        await fulfillment(of: [done], timeout: 8)
        XCTAssertFalse(store.busy("photo"))
        store.send(endpoint, operation: "cancel", success: { _, state in
            XCTFail("Cancelled request completed"); return state
        }, failure: { _, state in
            XCTFail("Cancelled request ran its failure callback"); return state
        })
        store.cancel("cancel")
        XCTAssertEqual(store.status["cancel"], "Cancelled")
        // Encode an AAC clip from zero samples. This tests upload bytes
        // without recording the Mac's microphone or sending ambient audio.
        let audio = try MediaFiles.create("m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        do {
            let writer = try AVAudioFile(forWriting: audio, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1])
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: writer.processingFormat, frameCapacity: 4096))
            pcm.frameLength = 4096
            let channel = try XCTUnwrap(pcm.floatChannelData?[0])
            channel.update(repeating: 0, count: Int(pcm.frameLength))
            try writer.write(from: pcm)
        }
        let length = try Data(contentsOf: audio).count
        XCTAssertGreaterThan(length, 0)
        let audioDone = expectation(description: "audio file uploaded")
        store.send(endpoint, payload: .file(audio.lastPathComponent), mime: "audio/mp4", success: { response, state in
            XCTAssertEqual(response, "stored audio/mp4 (\(length) bytes)")
            audioDone.fulfill()
            return state
        }, failure: { reason, state in
            XCTFail(reason)
            audioDone.fulfill()
            return state
        })
        await fulfillment(of: [audioDone], timeout: 8)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try MediaFiles.resolve(reference))
    }
}
#endif
