// Tap-to-talk for a Mobile.GraphVoice watch app. `soma watch` adds this file
// to the app target only, with the endpoint, its SPKI pin and its bearer key
// in Info.plist. Tap the graph to start recording and tap again to send;
// the endpoint answers {"heard", "reply", "audio": {"type", "data"}}.
import AVFoundation
import CryptoKit
import Security
import SwiftUI
import WatchKit

private struct VoiceEndpoint {
    /// The endpoint, then any fallbacks (`SomaVoiceFallbackURLs`) that serve
    /// the same certificate and key, e.g. over a VPN away from home.
    let urls: [URL]
    let pin: String
    let key: String

    static let configured: VoiceEndpoint? = {
        let info = Bundle.main
        guard let address = info.object(forInfoDictionaryKey: "SomaVoiceURL") as? String,
              let url = URL(string: address),
              let pin = info.object(forInfoDictionaryKey: "SomaVoicePin") as? String,
              let key = info.object(forInfoDictionaryKey: "SomaVoiceKey") as? String else { return nil }
        let fallbacks = (info.object(forInfoDictionaryKey: "SomaVoiceFallbackURLs") as? [String] ?? []).compactMap(URL.init(string:))
        return VoiceEndpoint(urls: [url] + fallbacks, pin: pin, key: key)
    }()
}

/// `sha256/BASE64` of a P-256 certificate's SubjectPublicKeyInfo, the form
/// `openssl` and agora's voice endpoint print.
enum SomaVoicePin {
    // DER of the P-256 SPKI header; the uncompressed public point follows.
    private static let p256: [UInt8] = [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce,
        0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00]

    static func pin(of certificate: SecCertificate) -> String? {
        guard let key = SecCertificateCopyKey(certificate),
              let attributes = SecKeyCopyAttributes(key) as? [CFString: Any],
              attributes[kSecAttrKeyType] as? String == kSecAttrKeyTypeECSECPrimeRandom as String,
              (attributes[kSecAttrKeySizeInBits] as? NSNumber)?.intValue == 256,
              let point = SecKeyCopyExternalRepresentation(key, nil) as Data?, point.count == 65 else { return nil }
        return "sha256/" + Data(SHA256.hash(data: Data(p256) + point)).base64EncodedString()
    }
}

private final class VoiceClient: NSObject, URLSessionDelegate {
    struct Reply: Decodable {
        struct Audio: Decodable { let type: String; let data: String }
        let heard: String
        let reply: String
        let audio: Audio?
    }
    private struct Failure: Decodable { let error: String }
    struct Refused: LocalizedError { let errorDescription: String? }

    let endpoint: VoiceEndpoint
    // The endpoint waits for the agent, so allow it minutes rather than seconds.
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 330
        configuration.timeoutIntervalForResource = 360
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    /// The address that answered last; the next turn checks it first.
    private var preferred = 0

    init(endpoint: VoiceEndpoint) { self.endpoint = endpoint }

    /// With fallbacks, the first address that answers a health check within a
    /// few seconds. A turn can't be retried elsewhere once it was sent, so
    /// reachability is settled before the recording goes out. Only failing to
    /// connect moves on: an address that answers with the wrong certificate
    /// is used, so the turn reports that instead of a timeout elsewhere.
    private func reachable() async throws -> URL {
        let urls = endpoint.urls
        guard urls.count > 1 else { return urls[0] }
        for index in (0..<urls.count).map({ (preferred + $0) % urls.count }) {
            var request = URLRequest(url: urls[index].appendingPathComponent("health"),
                                     cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            request.setValue("Bearer " + endpoint.key, forHTTPHeaderField: "Authorization")
            do {
                _ = try await session.data(for: request)
            } catch let error as URLError where Self.unreachable(error) {
                continue
            } catch {}
            preferred = index
            return urls[index]
        }
        throw URLError(.cannotConnectToHost)
    }

    static func unreachable(_ error: URLError) -> Bool {
        [.timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .networkConnectionLost,
         .notConnectedToInternet].contains(error.code)
    }

    func send(_ recording: URL) async throws -> Reply {
        var request = URLRequest(url: try await reachable(), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 330)
        request.httpMethod = "POST"
        request.setValue("audio/mp4", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + endpoint.key, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.upload(for: request, fromFile: recording)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw Refused(errorDescription: message ?? "The voice endpoint answered \(http.statusCode).")
        }
        return try JSONDecoder().decode(Reply.self, from: data)
    }

    // The certificate is self-signed: trust exactly the pinned key, nothing else.
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              SomaVoicePin.pin(of: leaf) == endpoint.pin else {
            return completionHandler(.cancelAuthenticationChallenge, nil)
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

@MainActor final class SomaVoice: NSObject, ObservableObject, AVAudioPlayerDelegate, AVAudioRecorderDelegate {
    enum Phase: Equatable {
        case idle, listening, thinking
        case answer(String, playing: Bool)
        case failed(String)
    }

    @Published private(set) var phase = Phase.idle
    private let client = VoiceEndpoint.configured.map { VoiceClient(endpoint: $0) }
    private let recording = FileManager.default.temporaryDirectory.appendingPathComponent("soma-voice.m4a")
    // Set while a tap is starting a recording (asking for the microphone).
    private var starting = false
    private var started = Date()
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?

    /// One tap starts listening; the next sends what was recorded. VoiceOver's
    /// "Talk" action does the same.
    func toggle() {
        switch phase {
        case .listening: finish()
        case .thinking: return
        default:
            if starting { starting = false; return }  // A second tap before the microphone opened.
            stopPlayback()
            phase = .idle
            starting = true
            Task { await record() }
        }
    }

    /// Send what is being recorded, if anything; the app is leaving the screen.
    func stop() {
        starting = false
        if phase == .listening { finish() }
    }

    private func finish() {
        guard phase == .listening, let recorder else { return }
        recorder.stop()
        self.recorder = nil
        // Two quick taps are not a question.
        guard Date().timeIntervalSince(started) >= 0.4 else {
            phase = .idle
            deactivate()
            return
        }
        WKInterfaceDevice.current().play(.stop)
        phase = .thinking
        Task { await send() }
    }

    func dismiss() {
        stopPlayback()
        phase = .idle
    }

    private func record() async {
        guard client != nil else { return fail("This build has no voice endpoint.") }
        guard await AVAudioApplication.requestRecordPermission() else {
            return fail("Allow the microphone for this app in Settings.")
        }
        guard starting else { return }
        starting = false
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playAndRecord, mode: .default)
            try audio.setActive(true)
            let recorder = try AVAudioRecorder(url: recording, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
            recorder.delegate = self
            guard recorder.record(forDuration: 60) else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            started = Date()
            phase = .listening
            WKInterfaceDevice.current().play(.start)
        } catch {
            fail("Recording failed: \(error.localizedDescription)")
        }
    }

    private func send() async {
        guard let client else { return }
        do {
            let reply = try await client.send(recording)
            try? FileManager.default.removeItem(at: recording)
            WKInterfaceDevice.current().play(.success)
            let text = reply.reply.isEmpty ? "No reply." : reply.reply
            if let audio = reply.audio, let data = Data(base64Encoded: audio.data),
               let player = try? AVAudioPlayer(data: data) {
                player.delegate = self
                self.player = player
                phase = .answer(text, playing: player.play())
            } else {
                phase = .answer(text, playing: false)
                deactivate()
            }
        } catch {
            try? FileManager.default.removeItem(at: recording)
            fail(describe(error))
        }
    }

    private func describe(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .cancelled?: return "The voice endpoint's certificate doesn't match this build."
        case .timedOut?: return "No answer in time. Check the chat on the Mac."
        case .cannotConnectToHost?, .cannotFindHost?, .notConnectedToInternet?, .networkConnectionLost?:
            return (VoiceEndpoint.configured?.urls.count ?? 1) > 1
                ? "Can't reach the voice endpoint at any of its addresses."
                : "Can't reach the voice endpoint. It answers only on the home network."
        default: return error.localizedDescription
        }
    }

    private func fail(_ message: String) {
        recorder?.stop()
        recorder = nil
        phase = .failed(message)
        WKInterfaceDevice.current().play(.failure)
        deactivate()
    }

    private func stopPlayback() {
        player?.stop()
        player = nil
        deactivate()
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // The recording reached its 60-second limit: send it as if tapped.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            if self.recorder === recorder { finish() }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.player != nil else { return }
            self.player = nil
            if case .answer(let text, _) = phase { phase = .answer(text, playing: false) }
            deactivate()
        }
    }
}

private struct VoiceStatus: View {
    @ObservedObject var voice: SomaVoice

    var body: some View {
        switch voice.phase {
        case .idle:
            EmptyView()
        case .listening:
            badge("Listening · tap to send") { Image(systemName: "mic.fill").foregroundStyle(.red) }
        case .thinking:
            badge("Thinking") { ProgressView().frame(width: 16, height: 16) }
        case .answer(let text, let playing):
            card(text, icon: playing ? "speaker.wave.2.fill" : nil)
        case .failed(let message):
            card(message, icon: "exclamationmark.triangle.fill")
        }
    }

    private func badge<Icon: View>(_ title: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 4) {
            icon()
            Text(title).font(.caption2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.thinMaterial, in: Capsule())
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier("voice-status")
    }

    private func card(_ text: String, icon: String?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if let icon { Image(systemName: icon).font(.caption) }
                Text(verbatim: text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
        }
        .background(.black.opacity(0.85))
        .contentShape(Rectangle())
        .onTapGesture { voice.dismiss() }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("voice-reply")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Dismiss"))
    }
}

/// Tap the graph to start listening and tap again to send.
struct GraphVoiceTap: ViewModifier {
    @StateObject private var voice = SomaVoice()
    @Environment(\.scenePhase) private var scene

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { voice.toggle() })
            .onChange(of: scene) { _, phase in if phase == .background { voice.stop() } }
            .accessibilityAction(named: Text("Talk")) { voice.toggle() }
            .overlay { VoiceStatus(voice: voice) }
    }
}
