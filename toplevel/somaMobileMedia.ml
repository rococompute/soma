(* Swift runtime fragments included only by programs using these widgets. *)
let files = {swift|
enum MediaFiles {
    static let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SomaMedia", isDirectory: true)

    static func create(_ ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(UUID().uuidString + "." + ext)
    }

    static func resolve(_ reference: String) throws -> URL {
        let parts = reference.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])),
              id.uuidString == parts[0], ["jpg", "m4a"].contains(String(parts[1])) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let url = directory.appendingPathComponent(reference)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return url
    }
}
|swift}

let photo = {swift|
// soma-requires: camera
struct StillCamera: UIViewControllerRepresentable {
    var capture: (UIImage?) -> Void
    var cancel: () -> Void

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let owner: StillCamera
        init(_ owner: StillCamera) { self.owner = owner }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { owner.cancel() }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            owner.capture(info[.originalImage] as? UIImage)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = ["public.image"]
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
}

struct PhotoButton: View {
    let title: String
    let captured: (String) -> Void
    let cancelled: () -> Void
    let denied: () -> Void
    let failure: (String) -> Void
    var report: (String) -> Void = { _ in }
    @State private var presenting = false
    @State private var requesting = false

    static func save(_ image: UIImage?) throws -> String {
        guard let data = image?.jpegData(compressionQuality: 0.9) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = try MediaFiles.create("jpg")
        try data.write(to: url, options: .atomic)
        return url.lastPathComponent
    }

    var body: some View {
        Button {
            report("Requesting camera")
            requesting = true
            Task { @MainActor in
                defer { requesting = false }
                let access = AVCaptureDevice.authorizationStatus(for: .video)
                guard access != .denied && access != .restricted else { report("Failed"); denied(); return }
                guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                    report("Failed"); failure("Camera unavailable"); return
                }
                guard await AVCaptureDevice.requestAccess(for: .video) else { report("Failed"); denied(); return }
                presenting = true
            }
        } label: { Text(verbatim: title) }
        .disabled(requesting)
        .fullScreenCover(isPresented: $presenting) {
            StillCamera(capture: { image in
                presenting = false
                do {
                    let ref = try Self.save(image)
                    report("Completed"); captured(ref)
                } catch { report("Failed"); failure(error.localizedDescription) }
            }, cancel: { presenting = false; report("Cancelled"); cancelled() })
            .ignoresSafeArea()
            .interactiveDismissDisabled()
        }
    }
}
|swift}

let audio = {swift|
// soma-requires: microphone
@MainActor final class VoiceRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published private(set) var busy = false
    @Published private(set) var recording = false
    private var active: AVAudioRecorder?
    private var permission: Task<Void, Never>?
    private var finished: ((String) -> Void)?
    private var failure: ((String) -> Void)?
    private var stopped = false

    func start(finished: @escaping (String) -> Void, denied: @escaping () -> Void,
               failure: @escaping (String) -> Void) {
        guard !busy else { return }
        busy = true
        permission = Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled else { return }
            guard allowed else { busy = false; denied(); return }
            let session = AVAudioSession.sharedInstance()
            var output: URL?
            do {
                try session.setCategory(.playAndRecord, mode: .default)
                try session.setActive(true)
                let url = try MediaFiles.create("m4a")
                output = url
                let recorder = try AVAudioRecorder(url: url, settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100,
                    AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
                recorder.delegate = self
                guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
                active = recorder
                self.finished = finished
                self.failure = failure
                stopped = false
                recording = true
            } catch {
                if let output { try? FileManager.default.removeItem(at: output) }
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                busy = false
                failure(error.localizedDescription)
            }
        }
    }

    func stop() {
        guard recording, let active else { return }
        stopped = true
        recording = false
        active.stop()
    }

    private func complete(_ recorder: AVAudioRecorder, _ success: Bool, _ reason: String) {
        guard active === recorder else { return }
        let done = finished, failed = failure
        let accepted = success && stopped
        active = nil; finished = nil; failure = nil
        busy = false; recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if accepted { done?(recorder.url.lastPathComponent) }
        else {
            try? FileManager.default.removeItem(at: recorder.url)
            failed?(reason)
        }
    }
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in self.complete(recorder, flag, "Recording interrupted") }
    }
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in self.complete(recorder, false, error?.localizedDescription ?? "Audio encoding failed") }
    }
    func abandon() {
        permission?.cancel()
        if let active {
            active.stop()
            complete(active, false, "Recording interrupted")
        }
        busy = false
    }
}

struct AudioButtons: View {
    let startTitle: String
    let stopTitle: String
    let finished: (String) -> Void
    let denied: () -> Void
    let failure: (String) -> Void
    var report: (String) -> Void = { _ in }
    @StateObject private var recorder = VoiceRecorder()
    @Environment(\.scenePhase) private var phase
    var body: some View {
        HStack {
            Button { recorder.start(finished: { report("Completed"); finished($0) }, denied: { report("Failed"); denied() }, failure: { report("Failed"); failure($0) }) }
                label: { Text(verbatim: startTitle) }.disabled(recorder.busy)
            Button { recorder.stop() } label: { Text(verbatim: stopTitle) }.disabled(!recorder.recording)
        }
        .onChange(of: recorder.recording) { _, active in if active { report("Recording") } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue,
               recorder.recording { recorder.abandon() }
        }
        .onDisappear { recorder.abandon() }
        .onChange(of: phase) { _, phase in if phase == .background { recorder.abandon() } }
    }
}
|swift}
