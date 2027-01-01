import AppKit
import CoreMedia
import Observation
import ScreenCaptureKit

/// Holds what the window shows and reacts to the buttons. Record-only: a finished recording is
/// a set of separate files (see `RecordingOutputs`), and recording never merges the screen
/// video with anything (the Directing room makes new files afterwards). With the webcam on, the chosen microphone's sound
/// is recorded as a track inside the webcam file; with the webcam off, into its own .mic.m4a.
@MainActor
@Observable
final class RecorderModel {
    enum Phase: Equatable {
        case checkingPermission
        case needsPermission
        case starting
        case stopped      // preview not running (after an error)
        case previewing
        case recording
        case saving
    }

    private(set) var phase: Phase = .checkingPermission
    /// The files of the last finished recording (shown in the "Recording saved" panel).
    private(set) var lastRecording: RecordingOutputs?
    private(set) var errorMessage: String?
    /// True once we asked macOS and it still says no (usually means: quit and reopen).
    private(set) var askedForPermission = false
    private(set) var recordingStartedAt: Date?
    /// New recordings go into this project. nil until you made one.
    var project: Project? { didSet { if project != oldValue { lastRecording = nil } } }

    // MARK: Webcam

    /// Webcam on/off. Always off when the app starts: the camera only turns on when the user
    /// switches it on (the choice of camera is remembered, this switch is not).
    var webcamEnabled = false {
        didSet {
            guard webcamEnabled != oldValue else { return }
            Task { await webcamEnabled ? startWebcam() : stopWebcam() }
        }
    }
    /// Chosen camera (remembered); nil = the default camera.
    var selectedCameraID: String? = UserDefaults.standard.string(forKey: DefaultsKey.cameraID) {
        didSet {
            guard selectedCameraID != oldValue else { return }
            UserDefaults.standard.set(selectedCameraID, forKey: DefaultsKey.cameraID)
            if webcamEnabled, phase != .recording { Task { await startWebcam() } }
        }
    }
    private(set) var cameras: [CameraInfo] = []
    /// True while the camera picture is live.
    private(set) var webcamRunning = false
    /// Plain-language note about the webcam (no permission, no camera, camera stopped…).
    private(set) var webcamNotice: String?
    /// Show the "Open System Settings" button next to the notice.
    private(set) var webcamNeedsSettings = false

    /// How an external editor should show the webcam bubble (corner, size, shape, mirror).
    /// Metadata only: written into the `.webcam.json` at record time, never drawn into a video.
    /// Remembered between launches.
    var bubble: WebcamBubbleSettings = RecorderModel.loadBubble() {
        didSet {
            guard bubble != oldValue else { return }
            if let data = try? JSONEncoder().encode(bubble.sanitized) {
                UserDefaults.standard.set(data, forKey: DefaultsKey.bubble)
            }
        }
    }

    // MARK: Screen

    /// The connected displays, for the Screen menu.
    private(set) var displays: [DisplayInfo] = []
    /// The display being previewed and recorded (nil only when no display is known yet).
    private(set) var currentDisplayID: CGDirectDisplayID?
    /// The Screen menu's value. Picking a screen remembers it and, while previewing, switches the
    /// preview to it. Locked from pressing Start until the recording is saved.
    var selectedDisplayID: CGDirectDisplayID? {
        get { currentDisplayID }
        set {
            guard newValue != currentDisplayID, !displayChoiceLocked else { return }
            setDisplay(newValue, remember: true)
        }
    }
    /// Plain-language note about the screen choice (for example: the remembered screen is not connected).
    private(set) var displayNotice: String?
    /// The screen cannot change from pressing Start until the recording is saved.
    var displayChoiceLocked: Bool { isBusy }

    // MARK: Microphone

    /// The sound inputs and which one is chosen (remembered by its unique ID). Off unless the
    /// user picks one; a remembered microphone that is missing shows Off with a note.
    private(set) var microphone: MicrophoneChooser
    /// Plain-language note about a microphone problem (no permission, failed, unplugged…).
    private(set) var micProblem: String?
    /// Show the "Open System Settings" button next to the note.
    private(set) var micNeedsSettings = false
    /// Name of the microphone being recorded right now (shown while recording).
    private(set) var recordingMicName: String?
    /// True while the microphone's sound goes into the webcam file (shown while recording).
    private(set) var micIntoWebcam = false
    /// True between pressing Start Recording and the recording running (blocks a second press).
    private(set) var startingRecording = false

    /// Everything to say about the microphone, in one line (nil = nothing to say).
    var micNotice: String? {
        let parts = [micProblem, microphone.notice].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// The microphone picker's value: nil = Off, otherwise a device's unique ID. Locked while
    /// recording. Picking a microphone asks for the microphone permission if needed.
    var selectedMicrophoneID: String? {
        get { microphone.selectedID }
        set {
            guard newValue != microphone.selectedID, !micChoiceLocked,
                  microphone.choose(newValue) else { return }
            micPreference.save(id: microphone.savedID, name: microphone.savedName)
            micProblem = nil
            micNeedsSettings = false
            if newValue != nil { Task { _ = await checkMicrophonePermission() } }
        }
    }

    private var isRecordingOrSaving: Bool { phase == .recording || phase == .saving }
    /// From pressing Start until the recording is saved.
    var isBusy: Bool { isRecordingOrSaving || startingRecording }
    /// The microphone choice cannot change from pressing Start until the recording is saved, so
    /// the microphone recorded is always the one shown.
    var micChoiceLocked: Bool { isBusy }

    private enum DefaultsKey {
        /// No longer used (the switch is not remembered); removed from older settings at launch.
        static let oldWebcamEnabled = "recorder.webcamEnabled"
        static let cameraID = "recorder.cameraID"
        static let bubble = "recorder.webcamBubble"
        static let displayKey = "recorder.displayKey"
        static let displayID = "recorder.displayID"
    }

    private static func loadBubble() -> WebcamBubbleSettings {
        guard let data = UserDefaults.standard.data(forKey: DefaultsKey.bubble),
              data.count < 4096,
              let saved = try? JSONDecoder().decode(WebcamBubbleSettings.self, from: data) else {
            return WebcamBubbleSettings()
        }
        return saved.sanitized
    }

    @ObservationIgnored let engine = ScreenCaptureEngine()
    /// Watches for screens being plugged in or out.
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    @ObservationIgnored let webcam = WebcamCapture()
    @ObservationIgnored private let inputLogger = InputLogger()
    /// True while this recording also records the webcam.
    @ObservationIgnored private var recordingWebcam = false
    /// The bubble settings at the moment recording started (written into the .webcam.json).
    @ObservationIgnored private var recordingBubble = WebcamBubbleSettings()
    @ObservationIgnored let mic = MicrophoneCapture()
    @ObservationIgnored private let micDevices: AudioInputDeviceListing
    @ObservationIgnored private let micPreference: MicrophonePreference
    /// True while this recording also records the microphone.
    @ObservationIgnored private var recordingMic = false
    /// True while you are in one of the other rooms.
    @ObservationIgnored private var resting = false
    /// Keeps the Mac and its screen awake while you record.
    @ObservationIgnored private var awake: StayAwake?
    /// Holds the files of the running recording.
    @ObservationIgnored private var recordingFolder: URL?

    init(micDevices: AudioInputDeviceListing = SystemAudioInputDevices(),
         micPreference: MicrophonePreference = MicrophonePreference()) {
        self.micDevices = micDevices
        self.micPreference = micPreference
        let saved = micPreference.load()
        microphone = MicrophoneChooser(savedID: saved.id, savedName: saved.name)
        // Listing the microphones records nothing and needs no permission.
        microphone.update(devices: micDevices.audioInputDevices(), locked: false)
        UserDefaults.standard.removeObject(forKey: DefaultsKey.oldWebcamEnabled)
        mic.onDevicesChanged = { [weak self] in self?.refreshMicrophones() }
        mic.onProblem = { [weak self] message in self?.micProblem = message }
        mic.watchDeviceList()
        refreshDisplays()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDisplays() }
        }
        engine.onUnexpectedStop = { [weak self] error in
            guard let self, self.phase != .saving else { return }
            let wasRecording = self.phase == .recording
            // Right away, so that nothing else can stop this recording in the meantime.
            self.phase = wasRecording ? .saving : .stopped
            Task {
                // Keep what was recorded so far, and say so.
                if wasRecording { await self.save(because: Self.stoppedEarlyMessage) }
                let said = wasRecording ? self.errorMessage : nil
                self.errorMessage = nil
                self.phase = .stopped
                self.handle(error)
                if let said { self.errorMessage = [self.errorMessage, said].compactMap { $0 }.joined(separator: " ") }
                self.lookAtDevices()
            }
        }
        webcam.onProblem = { [weak self] message in
            guard let self else { return }
            self.webcamNotice = message
            self.webcamNeedsSettings = false
            self.webcamRunning = false
        }
    }

    /// Called when the window appears.
    func onAppear() async {
        guard phase == .checkingPermission else { return }
        if ScreenPermission.isGranted {
            await startPreview()
        } else {
            phase = .needsPermission
        }
    }

    #if DEBUG
    /// Shows a state without touching the screen, the camera or the microphone, so the tests can
    /// make pictures of the window. Not in the packaged app.
    func pretend(_ phase: Phase, webcam: Bool = false, saved: RecordingOutputs? = nil, problem: String? = nil) {
        self.phase = phase
        displays = [DisplayInfo(id: 1, key: "1", name: "Built-in Retina Display", width: 1512, height: 982, isMain: true)]
        webcamEnabled = webcam
        webcamRunning = webcam
        webcamNotice = nil
        micProblem = nil
        recordingMicName = phase == .recording ? microphone.selectedDevice?.name : nil
        lastRecording = saved
        errorMessage = problem
        recordingStartedAt = phase == .recording ? Date().addingTimeInterval(-83) : nil
    }
    #endif

    /// Turns the camera and the screen preview off while you are in another room.
    func rest() async {
        guard !isRecordingOrSaving, !startingRecording else { return }
        resting = true
        await stopWebcam()
        if engine.isCapturing { await engine.stopCapture() }
        if phase == .previewing { phase = .stopped }
    }

    /// Turns them back on.
    func wake() async {
        resting = false
        guard phase == .stopped, !startingRecording else { return }
        await startPreview()
    }

    func requestPermission() async {
        let granted = ScreenPermission.request()
        askedForPermission = true
        if granted {
            await startPreview()
        }
    }

    func startPreview() async {
        errorMessage = nil
        phase = .starting
        do {
            try await engine.startCapture(displayID: currentDisplayID)
            // If the chosen screen had just gone, the main one is used: show what is really recorded.
            if let actual = engine.geometry?.displayID, actual != currentDisplayID {
                currentDisplayID = actual
            }
            phase = .previewing
        } catch {
            handle(error)
        }
        if webcamEnabled, !webcamRunning, !resting {
            await startWebcam()
        }
        // You went to another room while this was starting.
        if resting { await rest() }
    }

    /// Reads the list of connected screens again (also runs by itself when a screen is plugged
    /// in or out). Keeps the current choice while recording; otherwise picks the remembered
    /// screen, or the main one if it is not connected.
    func refreshDisplays() {
        displays = DisplayList.connectedDisplays()
        if displayChoiceLocked { return }
        let savedKey = UserDefaults.standard.string(forKey: DefaultsKey.displayKey)
        let savedNumber = UserDefaults.standard.object(forKey: DefaultsKey.displayID) as? Int
        let savedID = savedNumber.flatMap { CGDirectDisplayID(exactly: $0) }
        let chosen = DisplayChooser.choose(savedKey: savedKey, savedID: savedID, from: displays)
        displayNotice = DisplayChooser.rememberedIsMissing(savedKey: savedKey, from: displays)
            ? "The screen you picked last time is not connected, so the main screen is used. It is picked again when you plug it back in."
            : nil
        // Never forgets the remembered screen here: it is picked again when it comes back.
        if chosen?.id != currentDisplayID { setDisplay(chosen?.id, remember: false) }
    }

    /// Switches to a display. `remember` saves it as the user's choice. While previewing, the
    /// preview moves to the new screen.
    private func setDisplay(_ id: CGDirectDisplayID?, remember: Bool) {
        currentDisplayID = id
        if remember, let display = displays.first(where: { $0.id == id }) {
            UserDefaults.standard.set(display.key, forKey: DefaultsKey.displayKey)
            UserDefaults.standard.set(Int(display.id), forKey: DefaultsKey.displayID)
            displayNotice = nil
        }
        if !displayChoiceLocked, !resting, engine.isCapturing || phase == .stopped {
            Task { await restartPreview() }
        }
    }

    /// Stops the preview and starts it again on the chosen screen. Never during a recording.
    private func restartPreview() async {
        guard !displayChoiceLocked else { return }
        if engine.isCapturing { await engine.stopCapture() }
        guard !displayChoiceLocked else { return }
        await startPreview()
    }

    func startRecording() async {
        guard !startingRecording, !isRecordingOrSaving else { return }
        startingRecording = true
        defer { startingRecording = false }
        errorMessage = nil
        lastRecording = nil
        guard let project else {
            errorMessage = "Make a project first, so the recording has a place to go."
            return
        }
        if let room = await Task.detached(operation: { Drive(of: project.folder).room }).value, room < Drive.least {
            errorMessage = "There is too little room on the drive to record: \(room.asSize). Throw something away first, or work from another folder."
            return
        }
        if !engine.isCapturing {
            await startPreview()
            guard engine.isCapturing else { return }
        }
        // The microphone is opened first (it can take a moment), so its file starts together
        // with the screen video. Any microphone problem only shows a note.
        let micReady = await prepareMicrophoneForRecording()
        do {
            let url = try project.newRecording()
            recordingFolder = url.deletingLastPathComponent()
            try engine.startRecording(to: url)
            if let geometry = engine.geometry {
                inputLogger.start(geometry: geometry)
            }
            // With a microphone, the webcam file gets a sound track for it.
            let webcamWriter = startWebcamRecording(screenURL: url, withSound: micReady)
            if micReady { await startMicRecording(screenURL: url, webcamWriter: webcamWriter) }
            let start = Date()
            recordingStartedAt = start
            phase = .recording
            awake = StayAwake("Recording", screen: true)
            Task { await lookAfter(url, since: start) }
        } catch {
            if micReady { await cancelMicRecording() }
            clearAway()
            handle(error)
        }
    }

    func stopRecording() async { await stopRecording(because: nil) }

    /// With `why`, it wasn't you who stopped it.
    private func stopRecording(because why: String?) async {
        guard phase == .recording else { return }
        phase = .saving
        await save(because: why)
        phase = engine.isCapturing ? .previewing : .stopped
        lookAtDevices()
    }

    /// A microphone or a screen that was unplugged during the recording now shows.
    private func lookAtDevices() {
        refreshMicrophones()
        refreshDisplays()
    }

    /// Nothing came of this recording, so its folder goes too.
    private func clearAway() {
        if let recordingFolder { Project.removeEmpty(recordingFolder) }
        recordingFolder = nil
    }

    /// Saves the running recording with everything that belongs to it, or clears away what is left
    /// when it can't be saved.
    private func save(because why: String?) async {
        // Everything at once. The screen file of a long recording can take a while to close, and you
        // don't expect to be heard or seen anymore.
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        mic.letGo(at: end)
        webcam.letGo(at: end)
        inputLogger.letGo()
        do {
            let finished = try await engine.stopRecording()
            var outputs = RecordingOutputs(screen: finished.url)
            outputs.cursorLog = saveCursorLog(for: finished)
            await saveWebcamAndMic(for: finished, into: &outputs)
            lastRecording = outputs
            let cutShort = finished.cutShort.map { "The recording stopped by itself, because it couldn't be saved any further: \($0) What was recorded before that is saved." }
            errorMessage = cutShort ?? why ?? errorMessage
        } catch {
            inputLogger.cancel()
            let hasMore = await saveTheRest()
            clearAway()
            errorMessage = error.localizedDescription + (hasMore ? " Your face or your voice is saved. You find it in Finder, in the folder of this recording." : "")
        }
        recordingFolder = nil
        recordingStartedAt = nil
        awake = nil
    }

    /// Without the screen, what else there is still counts.
    private func saveTheRest() async -> Bool {
        let sound = await stopMicRecording(), face = recordingWebcam ? try? await webcam.stopRecording() : nil
        recordingWebcam = false
        if mic.isRunning { await mic.stop() }
        return face != nil || sound?.separateFile != nil
    }

    /// Before the app quits: saves a running recording, or waits for one that is being saved.
    func finishUp() async {
        while isBusy {
            await stopRecording()
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Every few seconds, makes sure that a running recording is safe.
    private func lookAfter(_ url: URL, since start: Date) async {
        var isTimed = !recordingWebcam
        while true {
            try? await Task.sleep(for: .seconds(3))
            let room = await Task.detached { Drive(of: url).room }.value
            guard phase == .recording, recordingStartedAt == start else { return }
            let screen = engine.recordingState
            if let room, room < Drive.last {
                return await stopRecording(because: "The drive was almost full, so the recording was stopped and saved. Throw something away before you record again.")
            }
            if screen.problem != nil { return await stopRecording(because: nil) }
            engine.keepAlive()
            // After a crash, this is how your face and voice are lined up with the screen.
            if !isTimed, let begin = screen.start, let face = webcam.recordingStart {
                let timing = WebcamTrackInfo(offset: WebcamSync.offset(screenStartHostTime: begin, webcamStartHostTime: face), bubble: recordingBubble,
                                             audio: WebcamAudioInfo(hasAudio: micIntoWebcam))
                isTimed = (try? timing.write(to: WebcamTrackInfo.url(forVideo: url))) != nil
            }
        }
    }

    /// A recording that you throw away or move is no longer the one you just made.
    func forget(_ recording: DirectableRecording) {
        if lastRecording?.screen.path == recording.screen.path { lastRecording = nil }
    }

    /// Writes "<video name>.cursor.json" next to the video. The video is kept even if this fails.
    private func saveCursorLog(for finished: FinishedRecording) -> URL? {
        guard let log = inputLogger.finish(videoStartHostTime: finished.startHostTime) else { return nil }
        let url = CursorLog.url(forVideo: finished.url)
        do {
            try log.write(to: url)
            return url
        } catch {
            errorMessage = "The video was saved, but the cursor log could not be saved: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Webcam

    /// Asks for camera permission if needed, then starts the camera picture.
    /// Any problem only shows a note: screen recording is never affected.
    func startWebcam() async {
        webcamNotice = nil
        webcamNeedsSettings = false
        // Without this text in Info.plist macOS would stop the app on camera access.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            webcamNotice = "The webcam only works in the packaged app (./scripts/make-app.sh, then open build/\(Brand.name).app)."
            return
        }
        switch CameraPermission.state {
        case .denied:
            showCameraDenied()
            return
        case .notAsked:
            guard await CameraPermission.request() else {
                showCameraDenied()
                return
            }
        case .allowed:
            break
        }
        // Switched off while the question was open, or you went to another room. `wake` starts it there again.
        guard webcamEnabled, !resting else { return }
        refreshCameras()
        guard !cameras.isEmpty else {
            webcamNotice = WebcamError.noCamera.localizedDescription
            return
        }
        let cameraID = cameras.contains(where: { $0.id == selectedCameraID }) ? selectedCameraID : nil
        do {
            try await webcam.start(cameraID: cameraID)
            webcamRunning = webcamEnabled && !resting
            if !webcamRunning { await webcam.stop() }
        } catch {
            webcamRunning = false
            webcamNotice = error.localizedDescription
        }
    }

    func stopWebcam() async {
        await webcam.stop()
        webcamRunning = false
        webcamNotice = nil
        webcamNeedsSettings = false
    }

    func refreshCameras() {
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil,
              CameraPermission.state == .allowed else { return }
        cameras = WebcamCapture.availableCameras()
    }

    func openCameraSettings() {
        CameraPermission.openSystemSettings()
    }

    private func showCameraDenied() {
        webcamRunning = false
        webcamNotice = CameraPermission.deniedMessage
        webcamNeedsSettings = true
    }

    /// Starts the webcam file. With `withSound`, it gets a sound track for the microphone (the
    /// device's own format when known). Returns the writer so the microphone can feed it.
    private func startWebcamRecording(screenURL: URL, withSound: Bool) -> WebcamWriter? {
        recordingWebcam = false
        recordingBubble = bubble.sanitized
        guard webcamEnabled, webcamRunning else { return nil }
        let plan = withSound ? (mic.deviceFormat ?? WebcamAudioPlan(sampleRate: 48_000, channels: 1)) : nil
        let writer = WebcamWriter(url: WebcamTrackInfo.videoURL(forVideo: screenURL), audioPlan: plan)
        do {
            try webcam.startRecording(with: writer)
            recordingWebcam = true
            return writer
        } catch {
            webcamNotice = "The webcam is not being recorded: \(error.localizedDescription) The screen is still recorded."
            return nil
        }
    }

    /// Saves the webcam file (picture, plus the microphone sound when it went there) and its
    /// "<name>.webcam.json", and the separate "<name>.mic.m4a" + "<name>.mic.json" when there is
    /// one, then turns the microphone off. The screen video is kept whatever happens here.
    private func saveWebcamAndMic(for screen: FinishedRecording, into outputs: inout RecordingOutputs) async {
        // 1. Stop handing sound on first, so nothing arrives while the webcam file closes.
        let sound = await stopMicRecording()
        // 2. The webcam file, with both tracks.
        if let webcam = await saveWebcamRecording(for: screen) {
            outputs.webcamVideo = webcam.video
            outputs.webcamInfo = webcam.info
            outputs.webcamHasSound = webcam.hasSound
        }
        // 3. A separate microphone file (webcam off, or the webcam file could not take the sound).
        if let separate = sound?.separateFile, let mic = saveMicInfo(for: separate, screen: screen) {
            outputs.micAudio = mic.audio
            outputs.micInfo = mic.info
        }
        if let sound {
            if let problem = sound.separateFileProblem {
                micProblem = "The screen video was saved, but the microphone sound could not be: \(problem)"
            } else if sound.routedIntoWebcam, !outputs.webcamHasSound, outputs.micAudio == nil {
                micProblem = micProblem ?? "No microphone sound was saved: none reached the webcam file before it stopped."
            }
        }
        // 4. Microphone off (the Mac's microphone indicator goes out).
        if mic.isRunning { await mic.stop() }
    }

    /// Finishes "<name>.webcam.mov" and writes "<name>.webcam.json" (timing offset, bubble and
    /// audio metadata) next to the screen video, as separate files.
    private func saveWebcamRecording(for screen: FinishedRecording) async -> (video: URL, info: URL?, hasSound: Bool)? {
        guard recordingWebcam else { return nil }
        recordingWebcam = false
        do {
            let camera = try await webcam.stopRecording()
            var offset = WebcamSync.offset(screenStartHostTime: screen.startHostTime,
                                           webcamStartHostTime: camera.startHostTime)
            if !offset.isFinite || abs(offset) > 10 {
                // The clocks did not agree; better roughly in sync than far off.
                offset = 0
                webcamNotice = "The webcam timing looked wrong, so it was lined up with the start of the screen video."
            }
            if camera.pictureEndedEarly {
                webcamNotice = "The camera stopped during the recording. The webcam file has the picture up to then and the microphone sound until the end."
            }
            if camera.audio?.endedEarly == true, micProblem == nil {
                micProblem = "The microphone stopped during the recording. The sound up to then is in the webcam file."
            }
            let infoURL = WebcamTrackInfo.url(forVideo: screen.url)
            do {
                try WebcamTrackInfo(offset: offset, bubble: recordingBubble, audio: WebcamAudioInfo(track: camera.audio))
                    .write(to: infoURL)
            } catch {
                webcamNotice = "The webcam video was saved, but its timing file could not be: \(error.localizedDescription)"
                return (camera.url, nil, camera.audio != nil)
            }
            return (camera.url, infoURL, camera.audio != nil)
        } catch {
            try? FileManager.default.removeItem(at: WebcamTrackInfo.url(forVideo: screen.url))
            webcamNotice = "The screen video was saved, but the webcam video (and any microphone sound in it) could not be: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Microphone

    /// Reads the list of sound inputs again (Refresh button, or a device plugged in or out).
    /// Needs no permission. While recording, the choice never changes.
    func refreshMicrophones() {
        let before = microphone
        microphone.update(devices: micDevices.audioInputDevices(), locked: micChoiceLocked)
        if microphone.savedName != before.savedName {
            micPreference.save(id: microphone.savedID, name: microphone.savedName)
        }
    }

    func openMicrophoneSettings() {
        MicrophonePermission.openSystemSettings()
    }

    /// Asks for the microphone permission if it was never asked. Returns true when allowed.
    /// A refusal only shows a note (with the settings button): recording still works.
    private func checkMicrophonePermission() async -> Bool {
        // Without this text in Info.plist macOS would stop the app on microphone access.
        guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
            micProblem = "The microphone only works in the packaged app (./scripts/make-app.sh, then open build/\(Brand.name).app). No sound will be recorded."
            micNeedsSettings = false
            return false
        }
        switch MicrophonePermission.state {
        case .allowed:
            return true
        case .denied:
            showMicDenied()
            return false
        case .notAsked:
            if await MicrophonePermission.request() { return true }
            showMicDenied()
            return false
        }
    }

    private func showMicDenied() {
        micProblem = MicrophonePermission.deniedMessage
        micNeedsSettings = true
    }

    /// Opens exactly the chosen microphone, ready to record. Returns false (with a note) if the
    /// microphone is Off, missing, not allowed or fails; the recording then has no sound.
    private func prepareMicrophoneForRecording() async -> Bool {
        // Called with the choice already locked (`startingRecording`); one last look at the
        // device list first, so a microphone unplugged a moment ago shows Off instead.
        microphone.update(devices: micDevices.audioInputDevices(), locked: false)
        guard let deviceID = microphone.selectedID else { return false }
        micProblem = nil
        micNeedsSettings = false
        guard await checkMicrophonePermission() else { return false }
        // The choice could have changed while the permission prompt was open.
        guard microphone.selectedID == deviceID else { return false }
        do {
            try await mic.start(deviceID: deviceID, expectedName: microphone.selectedDevice?.name)
            return true
        } catch {
            micProblem = "The microphone is not being recorded: \(error.localizedDescription) The screen is still recorded."
            await mic.stop()
            return false
        }
    }

    /// Starts handing the microphone's sound on: into the webcam file when the webcam is being
    /// recorded (a separate .mic.m4a only as a fallback), otherwise into its own .mic.m4a.
    private func startMicRecording(screenURL: URL, webcamWriter: WebcamWriter?) async {
        recordingMic = false
        let separateURL = MicTrackInfo.audioURL(forVideo: screenURL)
        do {
            if let webcamWriter {
                try mic.startRecording(intoWebcam: webcamWriter, fallbackURL: separateURL)
            } else {
                try mic.startRecording(to: separateURL)
            }
            recordingMic = true
            recordingMicName = mic.deviceName
            micIntoWebcam = webcamWriter != nil
        } catch {
            micProblem = "The microphone is not being recorded: \(error.localizedDescription) The screen is still recorded."
            await mic.stop()
        }
    }

    /// Throws away an unfinished microphone file and turns the microphone off.
    private func cancelMicRecording() async {
        mic.cancelRecording()
        recordingMic = false
        recordingMicName = nil
        micIntoWebcam = false
        await mic.stop()
    }

    /// Stops handing on sound (the microphone keeps running until `saveWebcamAndMic` is done).
    private func stopMicRecording() async -> MicRecordingResult? {
        guard recordingMic else { return nil }
        recordingMic = false
        recordingMicName = nil
        micIntoWebcam = false
        do {
            return try await mic.stopRecording()
        } catch {
            micProblem = "The screen video was saved, but the microphone sound could not be: \(error.localizedDescription)"
            return nil
        }
    }

    /// Writes "<name>.mic.json" (timing offset) next to a separate "<name>.mic.m4a".
    private func saveMicInfo(for sound: FinishedMicRecording, screen: FinishedRecording) -> (audio: URL, info: URL?)? {
        var offset = sound.startHostTime - screen.startHostTime
        if !offset.isFinite || abs(offset) > 10 {
            // The clocks did not agree; better roughly in sync than far off.
            offset = 0
            micProblem = "The microphone timing looked wrong, so it was lined up with the start of the screen video."
        }
        let infoURL = MicTrackInfo.url(forVideo: screen.url)
        do {
            try MicTrackInfo(offset: offset, sampleRate: sound.sampleRate, channels: sound.channels).write(to: infoURL)
        } catch {
            micProblem = "The microphone sound was saved, but its timing file could not be: \(error.localizedDescription)"
            return (sound.url, nil)
        }
        return (sound.url, infoURL)
    }

    /// Opens Finder with all files of the last recording selected.
    func revealInFinder() {
        guard let files = lastRecording?.allFiles, !files.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(files)
    }

    nonisolated static let stoppedEarlyMessage = """
        The recording stopped early because macOS stopped the screen capture (for example, the \
        Screen Recording permission was turned off). The part recorded so far was saved.
        """

    private func handle(_ error: Error) {
        let userDeclined = (error as? SCStreamError)?.code == .userDeclined
        let outcome = Self.outcome(afterCaptureError: userDeclined, screenAllowed: ScreenPermission.isGranted, phase: phase)
        phase = outcome.phase
        if userDeclined { askedForPermission = true }
        if outcome.showError { errorMessage = error.localizedDescription }
    }

    /// What the window shows after a capture error. Pure, so it can be tested without touching
    /// the real permission: a declined or missing Screen Recording permission always leads to
    /// the permission panel (with its plain-language steps) instead of a raw error.
    nonisolated static func outcome(afterCaptureError userDeclined: Bool, screenAllowed: Bool,
                                    phase: Phase) -> (phase: Phase, showError: Bool) {
        if userDeclined || !screenAllowed { return (.needsPermission, false) }
        return (phase == .starting ? .stopped : phase, true)
    }
}
