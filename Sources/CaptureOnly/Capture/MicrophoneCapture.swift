import AVFoundation
import CoreMedia

/// Plain-language microphone errors.
enum MicrophoneError: LocalizedError {
    /// The chosen device is not connected. The app never falls back to another device.
    case deviceMissing(String?)
    case deviceUnavailable(String)
    case notRunning

    var errorDescription: String? {
        switch self {
        case .deviceMissing(let name):
            let which = MicrophoneChooser.displayName(name).map { "“\($0)”" } ?? "The chosen microphone"
            return "\(which) is not connected, so no sound is being recorded."
        case .deviceUnavailable(let detail):
            return "The microphone could not be started (\(detail))."
        case .notRunning:
            return "The microphone is not running."
        }
    }
}

/// The real list of sound inputs, from macOS. Listing does not record anything and needs no
/// microphone permission.
struct SystemAudioInputDevices: AudioInputDeviceListing {
    func audioInputDevices() -> [AudioInputDevice] {
        MicrophoneCapture.availableDevices()
    }
}

/// What happened to the microphone sound of one recording.
struct MicRecordingResult: Sendable {
    /// A separate "<name>.mic.m4a": always when the webcam was off; with the webcam on only if
    /// the webcam file could not take (the rest of) the sound.
    var separateFile: FinishedMicRecording?
    /// True if the sound was routed into the webcam file (some or all of it may be there).
    var routedIntoWebcam: Bool
    /// Plain-language reason, if a separate sound file was started but could not be saved.
    var separateFileProblem: String?
}

/// Records one chosen sound input with AVCaptureSession and hands the sound to a `MicSoundSink`:
/// - webcam on: the `WebcamWriter`, so the sound is a track inside "<name>.webcam.mov";
/// - webcam off: a `MicWriter`, its own "<name>.mic.m4a".
/// If the webcam file stops taking sound (the camera never sent a picture, or the file failed),
/// the rest of the sound goes to a separate "<name>.mic.m4a" instead, with a note: it is never
/// dropped silently. The sound is never put into the screen video, and any microphone problem
/// leaves the screen and webcam recordings untouched.
///
/// The session only runs while recording (so the Mac's microphone indicator is only on then).
/// It always opens exactly the device with the chosen unique ID, or fails: it never switches to
/// the default or another microphone by itself.
///
/// Thread safety:
/// - The start/stop methods are only used on the main actor; session changes run on `sessionQueue`.
/// - `router` and sample handling live on `sampleQueue`.
final class MicrophoneCapture: NSObject, @unchecked Sendable {
    /// Called (on the main actor) with a plain-language message if the microphone stops by itself.
    @MainActor var onProblem: ((String) -> Void)?
    /// Called (on the main actor) when a sound input is plugged in or unplugged.
    @MainActor var onDevicesChanged: (() -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let sessionQueue = DispatchQueue(label: "CaptureOnly.mic.session")
    private let sampleQueue = DispatchQueue(label: "CaptureOnly.mic.samples")

    @MainActor private(set) var isRunning = false
    @MainActor private(set) var deviceID: String?
    @MainActor private(set) var deviceName: String?
    /// The sound format the open device reports (rate and channels), for the webcam file's
    /// sound track. nil until `start` succeeds.
    @MainActor private(set) var deviceFormat: WebcamAudioPlan?
    @MainActor private var deviceObservers: [NSObjectProtocol] = []
    @MainActor private var sessionObservers: [NSObjectProtocol] = []

    /// Where the sound of the current recording goes. Only touched on `sampleQueue`.
    private var router: MicSoundRouter?
    /// When you pressed Stop, on the host clock. Only touched on `sampleQueue`.
    private var end: CMTime?

    @MainActor
    override init() {
        super.init()
        output.setSampleBufferDelegate(self, queue: sampleQueue)
    }

    /// Sound inputs on this Mac (built-in, USB, Bluetooth, wireless receivers, interfaces…).
    static func availableDevices() -> [AudioInputDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        var seen = Set<String>()
        return discovery.devices
            .filter { seen.insert($0.uniqueID).inserted }
            .map { AudioInputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// Starts telling `onDevicesChanged` when sound inputs come and go (no permission needed).
    @MainActor
    func watchDeviceList() {
        guard deviceObservers.isEmpty else { return }
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            deviceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let device = note.object as? AVCaptureDevice, device.hasMediaType(.audio) else { return }
                let goneID = name == AVCaptureDevice.wasDisconnectedNotification ? device.uniqueID : nil
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let goneID, self.isRunning, goneID == self.deviceID {
                        self.onProblem?(Self.disconnectedMessage(name: self.deviceName))
                    }
                    self.onDevicesChanged?()
                }
            })
        }
    }

    static func disconnectedMessage(name: String?) -> String {
        let which = MicrophoneChooser.displayName(name).map { "The microphone “\($0)”" } ?? "The microphone"
        return "\(which) was disconnected. The sound recorded up to then is kept; "
            + "the screen recording carries on. No other microphone was used."
    }

    /// Opens exactly the device with this unique ID and starts the session (nothing is written
    /// until `startRecording`). Check `MicrophonePermission` first.
    @MainActor
    func start(deviceID: String, expectedName: String?) async throws {
        guard AVCaptureDevice(uniqueID: deviceID) != nil else { throw MicrophoneError.deviceMissing(expectedName) }
        let opened: (name: String, format: WebcamAudioPlan?) = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(name: String, format: WebcamAudioPlan?), Error>) in
            sessionQueue.async { [self] in
                let input: AVCaptureDeviceInput
                let device: AVCaptureDevice
                do {
                    guard let found = AVCaptureDevice(uniqueID: deviceID) else { throw MicrophoneError.deviceMissing(expectedName) }
                    device = found
                    input = try AVCaptureDeviceInput(device: device)
                } catch {
                    continuation.resume(throwing: error as? MicrophoneError
                        ?? MicrophoneError.deviceUnavailable(error.localizedDescription))
                    return
                }
                session.beginConfiguration()
                for old in session.inputs { session.removeInput(old) }
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    continuation.resume(throwing: MicrophoneError.deviceUnavailable("it is in use or not supported"))
                    return
                }
                session.addInput(input)
                if !session.outputs.contains(output) {
                    guard session.canAddOutput(output) else {
                        session.commitConfiguration()
                        continuation.resume(throwing: MicrophoneError.deviceUnavailable("its sound cannot be read"))
                        return
                    }
                    session.addOutput(output)
                }
                session.commitConfiguration()
                if !session.isRunning { session.startRunning() }
                if session.isRunning {
                    let format = CMAudioFormatDescriptionGetStreamBasicDescription(device.activeFormat.formatDescription)?.pointee
                    let plan = format.map { WebcamAudioPlan(sampleRate: $0.mSampleRate, channels: Int($0.mChannelsPerFrame)) }
                    continuation.resume(returning: (device.localizedName, plan))
                } else {
                    continuation.resume(throwing: MicrophoneError.deviceUnavailable("it did not start"))
                }
            }
        }
        self.deviceID = deviceID
        deviceName = opened.name
        deviceFormat = opened.format
        isRunning = true
        watchSession()
    }

    /// Stops the session (and throws away any recording in progress).
    @MainActor
    func stop() async {
        cancelRecording()
        stopWatchingSession()
        isRunning = false
        deviceID = nil
        deviceName = nil
        deviceFormat = nil
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [self] in
                if session.isRunning { session.stopRunning() }
                for old in session.inputs { session.removeInput(old) }
                continuation.resume()
            }
        }
    }

    // MARK: - Recording

    /// Webcam off: records the sound into its own "<name>.mic.m4a".
    @MainActor
    func startRecording(to url: URL) throws {
        try begin(MicSoundRouter(separateFile: url))
    }

    /// Webcam on: records the sound into the webcam file (its sound track). `fallbackURL` is the
    /// separate "<name>.mic.m4a" used only if the webcam file cannot take the sound.
    @MainActor
    func startRecording(intoWebcam webcamWriter: WebcamWriter, fallbackURL: URL) throws {
        try begin(MicSoundRouter(webcam: webcamWriter, fallbackURL: fallbackURL))
    }

    @MainActor
    private func begin(_ newRouter: MicSoundRouter) throws {
        guard isRunning else { throw MicrophoneError.notRunning }
        try sampleQueue.sync {
            if router != nil { throw CaptureError.alreadyRecording }
            router = newRouter
            end = nil
        }
    }

    /// You pressed Stop. Nothing you say after `end` is recorded, however long it takes to save the
    /// files. What you said just before it can still be on its way, so that counts.
    func letGo(at end: CMTime) { sampleQueue.sync { self.end = end } }

    /// Stops recording. Finishes the separate sound file if there is one; sound inside the
    /// webcam file is finished together with the webcam video (`WebcamCapture.stopRecording`).
    @MainActor
    func stopRecording() async throws -> MicRecordingResult {
        let finished: MicSoundRouter? = sampleQueue.sync {
            let current = router
            router = nil
            return current
        }
        guard let finished else { throw CaptureError.notRecording }
        return await finished.finish()
    }

    /// Stops recording and deletes the separate sound file, if any (used when the screen
    /// recording failed). The webcam file is cancelled by the webcam capture itself.
    @MainActor
    func cancelRecording() {
        let current: MicSoundRouter? = sampleQueue.sync {
            let current = router
            router = nil
            return current
        }
        current?.cancel()
    }

    static let movedToSeparateFileMessage = """
        The webcam file could not take the microphone sound (the camera sent no picture, or the \
        webcam file stopped working), so the sound is now being saved as a separate .mic.m4a file \
        next to the screen video.
        """

    // MARK: - Problems while running

    @MainActor
    private func watchSession() {
        guard sessionObservers.isEmpty else { return }
        sessionObservers.append(NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            let detail = error?.localizedDescription ?? "unknown problem"
            MainActor.assumeIsolated {
                self?.onProblem?("The microphone stopped (\(detail)). The sound recorded up to then is kept; the screen recording carries on.")
            }
        })
    }

    @MainActor
    private func stopWatchingSession() {
        sessionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        sessionObservers.removeAll()
    }
}

// MARK: - Sound samples (run on sampleQueue)

extension MicrophoneCapture: AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let router, sampleBuffer.isValid else { return }
        // Put the sample time on the host clock, which the screen and webcam recordings also use.
        let pts = sampleBuffer.presentationTimeStamp
        let hostClock = CMClockGetHostTimeClock()
        let host = session.synchronizationClock.map { CMSyncConvertTime(pts, from: $0, to: hostClock) } ?? pts
        if let end, host > end { return }
        if router.route(sampleBuffer, hostTime: host) {
            Task { @MainActor [weak self] in
                self?.onProblem?(Self.movedToSeparateFileMessage)
            }
        }
    }
}
