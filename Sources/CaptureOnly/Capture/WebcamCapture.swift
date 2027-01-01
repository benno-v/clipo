import AVFoundation
import CoreMedia

/// One camera the user can pick.
struct CameraInfo: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

/// Plain-language webcam errors.
enum WebcamError: LocalizedError {
    case noCamera
    case cameraUnavailable(String)
    case notRunning

    var errorDescription: String? {
        switch self {
        case .noCamera: "No camera was found, so the webcam is off. Screen recording still works."
        case .cameraUnavailable(let detail): "The camera could not be started (\(detail)). Screen recording still works."
        case .notRunning: "The camera is not running."
        }
    }
}

/// Runs a camera with AVCaptureSession: a live preview layer for the recorder window, and
/// (while recording) hands frames to a `WebcamWriter`. Completely separate from the screen
/// capture, so any webcam problem leaves screen recording untouched. This class only handles
/// the picture; the microphone hands its sound to the same writer by itself.
///
/// Thread safety:
/// - The start/stop methods are only used on the main actor; session changes run on `sessionQueue`.
/// - `writer` and frame handling live on `frameQueue`.
final class WebcamCapture: NSObject, @unchecked Sendable {
    /// Live camera picture for the recorder window.
    let previewLayer: AVCaptureVideoPreviewLayer

    /// Called (on the main actor) with a plain-language message if the camera stops by itself.
    @MainActor var onProblem: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "CaptureOnly.webcam.session")
    private let frameQueue = DispatchQueue(label: "CaptureOnly.webcam.frames")

    @MainActor private(set) var isRunning = false
    @MainActor private(set) var cameraName: String?
    @MainActor private var observers: [NSObjectProtocol] = []

    /// Only touched on `frameQueue`.
    private var writer: WebcamWriter?
    /// When you pressed Stop, on the host clock. Only touched on `frameQueue`.
    private var end: CMTime?

    @MainActor
    override init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
    }

    /// Cameras on this Mac (built-in, external and Continuity cameras).
    static func availableCameras() -> [CameraInfo] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices.map { CameraInfo(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// Starts (or switches to) a camera. nil = the default camera.
    /// Check `CameraPermission` first; this throws if there is no usable camera.
    @MainActor
    func start(cameraID: String?) async throws {
        let device = cameraID.flatMap { AVCaptureDevice(uniqueID: $0) }
            ?? AVCaptureDevice.default(for: .video)
            ?? Self.firstCamera()
        guard let device else { throw WebcamError.noCamera }
        let deviceID = device.uniqueID
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async { [self] in
                let input: AVCaptureDeviceInput
                do {
                    guard let device = AVCaptureDevice(uniqueID: deviceID) else { throw WebcamError.noCamera }
                    input = try AVCaptureDeviceInput(device: device)
                } catch {
                    continuation.resume(throwing: error as? WebcamError
                        ?? WebcamError.cameraUnavailable(error.localizedDescription))
                    return
                }
                session.beginConfiguration()
                for old in session.inputs { session.removeInput(old) }
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    continuation.resume(throwing: WebcamError.cameraUnavailable("it is in use or not supported"))
                    return
                }
                session.addInput(input)
                // Full HD where the camera has it: your face fills the whole portrait frame at times.
                if session.canSetSessionPreset(.hd1920x1080) {
                    session.sessionPreset = .hd1920x1080
                } else if session.canSetSessionPreset(.hd1280x720) {
                    session.sessionPreset = .hd1280x720
                } else if session.canSetSessionPreset(.high) {
                    session.sessionPreset = .high
                }
                if !session.outputs.contains(output) {
                    guard session.canAddOutput(output) else {
                        session.commitConfiguration()
                        continuation.resume(throwing: WebcamError.cameraUnavailable("its picture cannot be read"))
                        return
                    }
                    session.addOutput(output)
                }
                session.commitConfiguration()
                if !session.isRunning { session.startRunning() }
                if session.isRunning {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: WebcamError.cameraUnavailable("it did not start"))
                }
            }
        }
        // Show the camera unmirrored; the recorder flips it only when the bubble's `mirror`
        // option is on, so the preview matches the metadata. The recorded file is never flipped.
        if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        cameraName = device.localizedName
        isRunning = true
        watchForProblems()
    }

    /// Stops the camera (and throws away any recording in progress).
    @MainActor
    func stop() async {
        cancelRecording()
        stopWatching()
        isRunning = false
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [self] in
                if session.isRunning { session.stopRunning() }
                continuation.resume()
            }
        }
    }

    private static func firstCamera() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified
        ).devices.first
    }

    // MARK: - Recording

    /// Starts handing frames to `newWriter` (made by the recorder, which decides whether the
    /// webcam file also gets a sound track).
    @MainActor
    func startRecording(with newWriter: WebcamWriter) throws {
        guard isRunning else { throw WebcamError.notRunning }
        try frameQueue.sync {
            if writer != nil { throw CaptureError.alreadyRecording }
            writer = newWriter
            end = nil
        }
    }

    /// You pressed Stop. No picture from after `end` is recorded, however long it takes to save the files.
    func letGo(at end: CMTime) { frameQueue.sync { self.end = end } }

    /// Host-clock time (seconds) of the first picture in the file being recorded, once there is one.
    @MainActor
    var recordingStart: Double? { frameQueue.sync { writer?.startHostTime } }

    /// Stops recording and returns the saved webcam file.
    @MainActor
    func stopRecording() async throws -> FinishedWebcamRecording {
        let finished: WebcamWriter? = frameQueue.sync {
            let current = writer
            writer = nil
            return current
        }
        guard let finished else { throw CaptureError.notRecording }
        return try await finished.finish()
    }

    /// Stops recording and deletes the webcam file (used when the screen recording failed).
    @MainActor
    func cancelRecording() {
        let current: WebcamWriter? = frameQueue.sync {
            let current = writer
            writer = nil
            return current
        }
        current?.cancel()
    }

    // MARK: - Problems while running

    @MainActor
    private func watchForProblems() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                                            object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            let detail = error?.localizedDescription ?? "unknown problem"
            MainActor.assumeIsolated {
                self?.onProblem?("The camera stopped (\(detail)). Screen recording carries on without it.")
            }
        })
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let name = (note.object as? AVCaptureDevice)?.localizedName
            MainActor.assumeIsolated {
                guard let self, self.isRunning, name == nil || name == self.cameraName else { return }
                self.onProblem?("The camera was disconnected. Screen recording carries on without it.")
            }
        })
    }

    @MainActor
    private func stopWatching() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }
}

// MARK: - Camera frames (run on frameQueue)

extension WebcamCapture: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let writer, sampleBuffer.isValid else { return }
        // Put the frame time on the host clock, which the screen recording also uses.
        let pts = sampleBuffer.presentationTimeStamp
        let hostClock = CMClockGetHostTimeClock()
        let host = session.synchronizationClock.map { CMSyncConvertTime(pts, from: $0, to: hostClock) } ?? pts
        if let end, host > end { return }
        writer.append(sampleBuffer, hostTime: host)
    }
}
