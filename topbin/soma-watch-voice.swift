// Tap-to-talk for watch apps: a Mobile.GraphVoice graph and the VoiceInput
// widget of a LiveApp. `soma watch` adds this file to the app target only,
// with the endpoint, its SPKI pin and its bearer key in Info.plist. A tap
// starts recording and the next tap sends it; the endpoint answers
// {"heard", "reply"?, "audio"?: {"type", "data"}}. VoiceInput needs only "heard".
import AVFoundation
import Combine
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
        let reply: String?
        let audio: Audio?
    }
    private struct Failure: Decodable { let error: String; let stage: String?; let heard: String? }
    enum TranscriptionError: Error { case noSpeech }
    struct Refused: LocalizedError { let errorDescription: String?; let stage: String?; let heard: String? }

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

    /// Upload one recording. Without `speak` the endpoint is asked to skip
    /// the spoken reply (`?speak=0`), for callers that only want the transcript.
    func send(_ recording: URL, speak: Bool = true) async throws -> Reply {
        var url = try await reachable()
        if !speak, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "speak", value: "0")]
            url = parts.url ?? url
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 330)
        request.httpMethod = "POST"
        request.setValue(recording.deletingPathExtension().lastPathComponent, forHTTPHeaderField: "Idempotency-Key")
        request.setValue("audio/mp4", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + endpoint.key, forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.upload(for: request, fromFile: recording)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            let failure = try? JSONDecoder().decode(Failure.self, from: data)
            if http.statusCode == 422, failure?.stage == nil || failure?.stage == "transcription",
               failure?.error == "no speech was recognized" {
                throw TranscriptionError.noSpeech
            }
            throw Refused(errorDescription: failure?.error ?? "The voice endpoint answered \(http.statusCode).", stage: failure?.stage, heard: failure?.heard)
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


/// What the endpoint answered for one recording.
struct SomaVoiceReply {
    let heard: String
    let reply: String?
    let audio: Data?
}

/// One recording at a time, from the tap that starts it to its upload. Every
/// change happens on the main actor and moves `phase` on, so a second tap,
/// the recording limit and leaving the screen can't each send the same
/// recording: whichever comes first acts and the others find nothing to do.
/// Each take ends with exactly one outcome, the microphone released and the
/// recording deleted.
@MainActor final class SomaVoiceCapture: NSObject, ObservableObject, AVAudioRecorderDelegate {
    enum Phase: Equatable { case idle, starting, listening, sending }
    enum Outcome {
        case reply(SomaVoiceReply)
        /// Abandoned before the microphone opened, or two quick taps.
        case cancelled
        case denied
        case noSpeech
        case agentFailed(String?, String)
        case failed(String)
    }

    @Published private(set) var phase = Phase.idle
    /// The longest recording in seconds; it is sent when reached. An app's
    /// Info.plist can shorten it with SomaVoiceLimit (tests do).
    static let limit = (Bundle.main.object(forInfoDictionaryKey: "SomaVoiceLimit") as? NSNumber)?.doubleValue ?? 60
    private let client = VoiceEndpoint.configured.map { VoiceClient(endpoint: $0) }
    private let speak: Bool
    private var take = UUID()
    private var recorder: AVAudioRecorder?
    private var file: URL?
    private var started = Date()
    private var report: (Outcome) -> Void = { _ in }

    /// `speak: false` asks the endpoint for the transcript only.
    init(speak: Bool) { self.speak = speak }

    /// The first tap starts a take and the next sends it. A tap while the
    /// microphone is still opening abandons the take; one while sending is ignored.
    func toggle(_ outcome: @escaping (Outcome) -> Void) {
        switch phase {
        case .idle: begin(outcome)
        case .starting: end(.cancelled)
        case .listening: finish()
        case .sending: break
        }
    }

    /// The screen or the app is going away: send what was recorded, and
    /// abandon a take whose microphone hasn't opened.
    func leave() {
        switch phase {
        case .starting: end(.cancelled)
        case .listening: finish()
        case .idle, .sending: break
        }
    }

    private func begin(_ outcome: @escaping (Outcome) -> Void) {
        guard client != nil else { return outcome(.failed("This build has no voice endpoint.")) }
        let take = UUID()
        self.take = take
        report = outcome
        phase = .starting
        Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard self.take == take, phase == .starting else { return }
            guard allowed else { return end(.denied) }
            do {
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.playAndRecord, mode: .default)
                try audio.setActive(true)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("soma-voice-\(take.uuidString).m4a")
                self.file = file
                let recorder = try AVAudioRecorder(url: file, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                    AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
                recorder.delegate = self
                guard recorder.record(forDuration: Self.limit) else { throw CocoaError(.fileWriteUnknown) }
                self.recorder = recorder
                started = Date()
                phase = .listening
                WKInterfaceDevice.current().play(.start)
            } catch {
                end(.failed("Recording failed: \(error.localizedDescription)"))
            }
        }
    }

    private func finish() {
        guard phase == .listening, let recorder, let file, let client else { return }
        self.recorder = nil
        recorder.stop()
        // Two quick taps are not a question.
        guard Date().timeIntervalSince(started) >= 0.4 else { return end(.cancelled) }
        WKInterfaceDevice.current().play(.stop)
        phase = .sending
        let take = self.take, speak = self.speak
        Task {
            let outcome: Outcome
            do {
                let answer = try await client.send(file, speak: speak)
                let heard = answer.heard.trimmingCharacters(in: .whitespacesAndNewlines)
                outcome = heard.isEmpty ? .noSpeech
                    : .reply(SomaVoiceReply(heard: heard, reply: answer.reply,
                                            audio: answer.audio.flatMap { Data(base64Encoded: $0.data) }))
            } catch VoiceClient.TranscriptionError.noSpeech {
                outcome = .noSpeech
            } catch let error as VoiceClient.Refused where error.stage == "agent" || error.stage == "audio" {
                outcome = .agentFailed(error.heard, error.localizedDescription)
            } catch {
                outcome = .failed(Self.describe(error))
            }
            guard self.take == take, phase == .sending else { return }
            end(outcome)
        }
    }

    /// Back to idle with the microphone released and the recording deleted,
    /// reporting the take's one outcome.
    private func end(_ outcome: Outcome) {
        recorder?.stop()
        recorder = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        take = UUID()
        phase = .idle
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let report = self.report
        self.report = { _ in }
        switch outcome {
        case .reply: WKInterfaceDevice.current().play(.success)
        case .noSpeech, .denied, .failed, .agentFailed: WKInterfaceDevice.current().play(.failure)
        case .cancelled: break
        }
        report(outcome)
    }

    static func describe(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .cancelled?: return "The voice endpoint's certificate doesn't match this build."
        case .timedOut?: return "No answer in time."
        case .cannotConnectToHost?, .cannotFindHost?, .notConnectedToInternet?, .networkConnectionLost?:
            return (VoiceEndpoint.configured?.urls.count ?? 1) > 1
                ? "Can't reach the voice endpoint at any of its addresses."
                : "Can't reach the voice endpoint. It answers only on the home network."
        default: return error.localizedDescription
        }
    }

    // The recording limit was reached (or the system stopped the recorder):
    // send it as if tapped. A stop of our own arrives after `recorder` was
    // cleared and does nothing.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            if self.recorder === recorder { finish() }
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        let reason = error?.localizedDescription ?? "audio encoding failed"
        Task { @MainActor in
            if self.recorder === recorder { end(.failed("Recording failed: \(reason)")) }
        }
    }
}

/// The graph's voice: a capture, then Gizmo's reply shown and spoken.
@MainActor final class SomaVoice: NSObject, ObservableObject, AVAudioPlayerDelegate {
    enum Phase: Equatable {
        case idle, listening, thinking, noSpeech
        case answer(String, playing: Bool)
        case failed(String)
    }

    private let capture = SomaVoiceCapture(speak: true)
    @Published private var shown: Phase?
    private var player: AVAudioPlayer?
    private var forward: AnyCancellable?

    override init() {
        super.init()
        forward = capture.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var phase: Phase {
        switch capture.phase {
        case .listening: return .listening
        case .sending: return .thinking
        case .idle, .starting: return shown ?? .idle
        }
    }

    /// One tap starts listening; the next sends what was recorded. VoiceOver's
    /// "Talk" action does the same.
    func toggle() {
        if capture.phase == .idle { stopPlayback(); shown = nil }
        capture.toggle { [weak self] in self?.show($0) }
    }

    /// Send what is being recorded, if anything; the app is leaving the screen.
    func stop() { capture.leave() }

    func dismiss() {
        stopPlayback()
        shown = nil
    }

    private func show(_ outcome: SomaVoiceCapture.Outcome) {
        switch outcome {
        case .cancelled: shown = nil
        case .noSpeech: shown = .noSpeech
        case .denied: shown = .failed("Allow the microphone for this app in Settings.")
        case .failed(let message), .agentFailed(_, let message): shown = .failed(message)
        case .reply(let reply):
            let text = (reply.reply ?? "").isEmpty ? "No reply." : reply.reply!
            if let data = reply.audio, let player = try? AVAudioPlayer(data: data) {
                try? AVAudioSession.sharedInstance().setActive(true)
                player.delegate = self
                self.player = player
                shown = .answer(text, playing: player.play())
            } else {
                shown = .answer(text, playing: false)
            }
        }
    }

    private func stopPlayback() {
        guard let player else { return }
        player.stop()
        self.player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            guard self.player != nil else { return }
            self.player = nil
            if case .answer(let text, _) = shown { shown = .answer(text, playing: false) }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

private struct VoiceIcon: View {
    let name: String
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 16

    init(_ name: String) { self.name = name }

    var body: some View {
        Image(name).resizable().scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct VoiceStatus: View {
    @ObservedObject var voice: SomaVoice

    var body: some View {
        switch voice.phase {
        case .idle:
            EmptyView()
        case .listening:
            badge("Listening · tap to send") { VoiceIcon("microphone-stage").foregroundStyle(.red) }
        case .thinking:
            badge("Thinking") { ProgressView().frame(width: 16, height: 16) }
        case .answer(let text, let playing):
            card(text, icon: playing ? "speaker-high" : nil)
        case .noSpeech:
            Button(action: voice.dismiss) {
                HStack(spacing: 5) {
                    VoiceIcon("microphone-stage")
                    Text("Nothing heard.")
                }
                .font(.footnote)
                .padding(8)
                .background(.thinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Dismiss"))
            .accessibilityIdentifier("voice-reply")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        case .failed(let message):
            card(message, icon: "warning")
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
                if let icon { VoiceIcon(icon) }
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

/// Mobile.VoiceInput: one microphone button. The first tap starts recording
/// and the same button then sends it; the recording limit, the app leaving
/// the foreground and the screen going away also send. The transcript, a
/// refused microphone or a failure reaches the model once per recording,
/// and the button is usable again afterwards.
struct SomaVoiceButton: View {
    let transcript: (String) -> Void
    let denied: () -> Void
    let failure: (String) -> Void
    let reply: ((String) -> Void)?
    let audio: ((String) -> Void)?
    let agentFailure: ((String) -> Void)?
    let report: (String) -> Void
    @StateObject private var capture: SomaVoiceCapture

    init(transcript: @escaping (String) -> Void, denied: @escaping () -> Void,
         failure: @escaping (String) -> Void, reply: ((String) -> Void)? = nil,
         audio: ((String) -> Void)? = nil, agentFailure: ((String) -> Void)? = nil,
         withAudio: Bool = false, report: @escaping (String) -> Void = { _ in }) {
        self.transcript = transcript
        self.denied = denied
        self.failure = failure
        self.reply = reply
        self.audio = audio
        self.agentFailure = agentFailure
        self.report = report
        _capture = StateObject(wrappedValue: SomaVoiceCapture(speak: withAudio))
    }
    @Environment(\.scenePhase) private var scene

    var body: some View {
        Button(action: tap) { label.frame(maxWidth: .infinity) }
            .disabled(capture.phase == .sending)
            .accessibilityLabel(Text(title))
            .accessibilityIdentifier("voice-input")
            .onChange(of: capture.phase) { _, phase in
                switch phase {
                case .listening: report("Recording")
                case .sending: report("Uploading")
                case .idle, .starting: break
                }
            }
            .onChange(of: scene) { _, phase in if phase == .background { capture.leave() } }
            .onDisappear { capture.leave() }
    }

    private var title: String {
        switch capture.phase {
        case .idle, .starting: return "Start listening"
        case .listening: return "Stop and send"
        case .sending: return "Sending"
        }
    }

    @ViewBuilder private var label: some View {
        switch capture.phase {
        case .idle, .starting:
            VoiceIcon("microphone-stage")
        case .listening:
            HStack(spacing: 6) {
                VoiceIcon("stop-fill").foregroundStyle(.red)
                Text("Listening")
            }
        case .sending:
            HStack(spacing: 6) {
                ProgressView().frame(width: 16, height: 16)
                Text("Sending")
            }
        }
    }

    private func tap() {
        capture.toggle { [report, transcript, denied, failure, reply, audio, agentFailure] outcome in
            switch outcome {
            case .reply(let turn):
                report("Completed")
                transcript(turn.heard)
                if let text = turn.reply { reply?(text) }
                if let bytes = turn.audio { audio?(bytes.base64EncodedString()) }
            case .agentFailed(let heard, let reason):
                report("Failed")
                if agentFailure != nil, let heard { transcript(heard) }
                (agentFailure ?? failure)(reason)
            case .noSpeech: report("Failed"); failure("Nothing heard.")
            case .denied: report("Failed"); denied()
            case .failed(let reason): report("Failed"); failure(reason)
            case .cancelled: report("Cancelled")
            }
        }
    }
}
