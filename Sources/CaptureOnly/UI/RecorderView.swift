import AppKit
import SwiftUI

/// The Record room: the live preview, the project and what gets recorded on the right, and one big
/// button along the bottom. Recording never merges or edits anything: the Directing room does that
/// afterwards, into a new file.
struct RecorderView<Rooms: View>: View {
    let model: RecorderModel
    let projects: ProjectsModel
    /// Switches between the rooms.
    let rooms: Rooms
    /// Opens a finished recording (its screen video) in the Directing room.
    let direct: (URL) -> Void
    @State private var isNaming = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                rooms
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            Hairline()
            switch model.phase {
            case .checkingPermission: Color.clear
            case .needsPermission: PermissionPanel(model: model)
            default: room
            }
        }
        .task { await model.onAppear() }
        .sheet(isPresented: $isNaming) {
            NameSheet(title: "What are you recording?", button: "Make a project and record") { name in
                if projects.make(name) != nil { start() }
            }
        }
    }

    private func start() { Task { await model.startRecording() } }

    private var room: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    preview
                    if let message = model.errorMessage { ProblemNote(text: message) }
                    if let recording = model.lastRecording {
                        RecordingSaved(recording: recording, reveal: model.revealInFinder) { direct(recording.screen) }
                    } else if model.errorMessage == nil, model.phase != .recording || model.recordingMicName != nil {
                        Text("Talk and click the way you would for a friend. If you slip up, say it again and carry on. Claude takes out the pauses, the false starts and the repeats.")
                            .foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 640, alignment: .leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                Hairline(isUpright: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.micNotice != nil || model.webcamNotice != nil { notices }
                        projectBlock
                        screenBlock
                        webcamBlock
                        microphoneBlock
                        if model.webcamEnabled { BubbleBlock(bubble: Bindable(model).bubble).disabled(model.isBusy) }
                    }
                }
                .scrollIndicators(.never)
                .frame(width: 372)
                .background(Theme.deck)
            }
            Hairline()
            deck
        }
    }

    // MARK: - The preview

    /// The preview is as wide or tall as your screen is, so there is nothing black around it.
    private var screenShape: CGFloat {
        guard let screen = model.displays.first(where: { $0.id == model.selectedDisplayID }) ?? model.displays.first,
              screen.width > 0, screen.height > 0 else { return 1.6 }
        return CGFloat(screen.width) / CGFloat(screen.height)
    }

    private var preview: some View {
        ZStack {
            CapturePreviewView(layer: model.engine.previewLayer)
            switch model.phase {
            case .starting:
                ProgressView("Starting screen preview…")
            case .stopped:
                Button("Start preview") { Task { await model.startPreview() } }.buttonStyle(LineButton())
            default:
                EmptyView()
            }
        }
        // Camera preview, placed and shaped like the bubble metadata says (a preview only:
        // nothing is drawn into the recording).
        .overlay {
            if model.webcamEnabled, model.webcamRunning {
                GeometryReader { proxy in
                    let bounds = CGRect(origin: .zero, size: proxy.size)
                    let screen = model.engine.geometry.map {
                        WebcamLayout.aspectFitRect(content: CGSize(width: $0.videoWidth, height: $0.videoHeight), in: bounds)
                    } ?? bounds
                    let rect = WebcamLayout.rect(settings: model.bubble, frame: screen, cameraAspect: 16.0 / 9.0)
                    WebcamBubbleView(layer: model.webcam.previewLayer, shape: model.bubble.shape,
                                     mirror: model.bubble.mirror)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                .allowsHitTesting(false)
            }
        }
        .aspectRatio(screenShape, contentMode: .fit)
        .overlay { CornerMarks(length: 14).stroke(model.phase == .recording ? Theme.red : Theme.edge, lineWidth: 1.5).padding(-8) }
        .frame(maxWidth: .infinity)
    }

    // MARK: - The big button

    private var deck: some View {
        HStack(spacing: 20) {
            switch model.phase {
            case .recording:
                Button { Task { await model.stopRecording() } } label: { Label("Stop recording", systemImage: "stop.fill") }
                    .buttonStyle(CommandButton())
                    .keyboardShortcut(.space, modifiers: [])
                if let start = model.recordingStartedAt {
                    TimelineView(.periodic(from: start, by: 1)) { context in time(context.date.timeIntervalSince(start), Theme.red) }
                }
            case .saving:
                ProgressView().controlSize(.small)
                Text("Saving…")
            default:
                // Every recording belongs to a project. Without one, you make one now.
                Button { if projects.target == nil { isNaming = true } else { start() } } label: { Label("Start recording", systemImage: "circle.fill") }
                    .buttonStyle(CommandButton(fill: Theme.redFill, ink: .white))
                    .disabled((model.phase != .previewing && model.phase != .stopped) || model.startingRecording || !projects.isReady || projects.missing != nil)
                    .keyboardShortcut(.space, modifiers: [])
                time(0, Theme.dim)
            }
            Spacer()
            if model.phase != .saving { Text(model.phase == .recording ? "The space bar stops it" : "The space bar starts it").small() }
        }
        .padding(.horizontal, 24)
        .frame(height: 76)
        .background(Theme.deck)
    }

    /// The time since you pressed Start, the way a launch counts it.
    private func time(_ seconds: Double, _ colour: Color) -> some View {
        let s = Int(max(0, seconds))
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Caps("T+", colour)
            Text(String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)).font(Theme.digits(28)).foregroundStyle(colour)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recorded for \(clock(seconds))")
    }

    // MARK: - What gets recorded

    private var notices: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 10) {
                if let notice = model.micNotice {
                    ProblemNote(text: notice, action: model.micNeedsSettings ? ("Open System Settings", { model.openMicrophoneSettings() }) : nil)
                }
                if let notice = model.webcamNotice {
                    ProblemNote(text: notice, action: model.webcamNeedsSettings ? ("Open System Settings", { model.openCameraSettings() }) : nil)
                }
            }
            .padding(18)
            Hairline()
        }
    }

    /// Where the recording goes, and how much room there is for it.
    private var projectBlock: some View {
        Block("Project") {
            ProjectMenu(model: projects)
            if let why = projects.missing ?? projects.problem {
                Text(why).small(Theme.amber)
            } else if let room = projects.room {
                let isLittle = room < Drive.little
                Text(isLittle ? "Only \(room.asSize) free on the drive. An hour can take up to 20 GB." : "\(room.asSize) free on the drive.").small(isLittle ? Theme.amber : Theme.soft)
            }
        }
    }

    /// Which screen to record. The menu only appears when more than one screen is connected.
    private var screenBlock: some View {
        Block("Screen") {
            if model.displays.count > 1 {
                Menu {
                    Picker("Screen", selection: Bindable(model).selectedDisplayID) {
                        ForEach(model.displays) { display in Text(display.label).tag(CGDirectDisplayID?.some(display.id)) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: {
                    MenuFace(text: model.displays.first { $0.id == model.selectedDisplayID }?.label ?? "Choose a screen")
                }
                .plainMenu()
                .help("The preview switches to it")
                .accessibilityLabel("Screen")
            } else if let only = model.displays.first {
                Text(only.name).lineLimit(1)
            }
            if let notice = model.displayNotice { Text(notice).small(Theme.amber) }
            Text("This window is left out. The pointer is added later, when you direct.").small()
        }
        .disabled(model.displayChoiceLocked)
    }

    /// Webcam on/off, the camera, and whether your face is mirrored.
    private var webcamBlock: some View {
        Block("Camera") {
            Toggle("Record my face", isOn: Bindable(model).webcamEnabled).toggleStyle(LineSwitch())
            if model.webcamEnabled {
                if model.cameras.count > 1 {
                    Menu {
                        Picker("Camera", selection: Bindable(model).selectedCameraID) {
                            Text("Default camera").tag(String?.none)
                            ForEach(model.cameras) { camera in Text(camera.name).tag(String?.some(camera.id)) }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    } label: {
                        MenuFace(text: model.cameras.first { $0.id == model.selectedCameraID }?.name ?? "Default camera")
                    }
                    .plainMenu()
                    .accessibilityLabel("Camera")
                }
                Toggle("Mirror my face", isOn: Bindable(model).bubble.mirror).toggleStyle(LineSwitch())
                    .help("Shows you the way a mirror does, here and in the finished video. Turn it off if writing on your clothes should be readable.")
            }
            Text(model.webcamEnabled ? "Your face gets its own file." : "Turn it on to be in the video.").small()
        }
        .disabled(model.isBusy)
    }

    /// Microphone choice: Off or one sound input, listed by name (no permission needed to list).
    /// With the webcam on, recorded as a track inside the webcam file; otherwise into its own
    /// separate file. Never put into the screen video.
    private var microphoneBlock: some View {
        Block("Microphone") {
            Button { model.refreshMicrophones() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Theme.soft)
                .help("Look for microphones again. The list also updates by itself when you plug one in.")
                .accessibilityLabel("Look for microphones again")
        } content: {
            Menu {
                Picker("Microphone", selection: Bindable(model).selectedMicrophoneID) {
                    Text("Off (no sound)").tag(String?.none)
                    ForEach(model.microphone.devices) { device in
                        Text(MicrophoneChooser.displayName(device.name) ?? "Unnamed microphone").tag(String?.some(device.id))
                    }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                MenuFace(text: chosenMicrophone ?? "Off (no sound)")
            }
            .plainMenu()
            .accessibilityLabel("Microphone")
            microphoneHint
        }
        .disabled(model.micChoiceLocked)
    }

    private var chosenMicrophone: String? {
        guard let id = model.selectedMicrophoneID else { return nil }
        return model.microphone.devices.first { $0.id == id }.flatMap { MicrophoneChooser.displayName($0.name) } ?? "Unnamed microphone"
    }

    @ViewBuilder
    private var microphoneHint: some View {
        if model.phase == .recording {
            if let name = model.recordingMicName {
                Text("Recording sound from “\(MicrophoneChooser.displayName(name) ?? "microphone")”.").small()
            } else {
                Text("No sound in this recording, so you can't direct it.").small(Theme.amber)
            }
        } else if model.selectedMicrophoneID == nil {
            Text("Choose one if you want to direct this recording. Claude edits from what you say.").small(Theme.amber)
        } else {
            Text(model.webcamEnabled && model.webcamRunning ? "Your voice goes into the same file as your face." : "Your voice gets its own file.").small()
        }
    }
}

/// Shown when the app is not yet allowed to record the screen.
private struct PermissionPanel: View {
    let model: RecorderModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Caps("One permission")
            Text("Let \(Brand.name) see your screen").font(.system(size: 24, weight: .semibold))
            Text("macOS wants you to allow this once. Nothing is recorded until you press Start recording.")
                .foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(ScreenPermission.steps.enumerated()), id: \.offset) { index, step in GuideStep(index + 1, step) }
            Text(ScreenPermission.switchIsOnAlready).small()
            HStack(spacing: 10) {
                // Asked already: what's left is opening the app again.
                if model.askedForPermission {
                    Button("Quit \(Brand.name)") { NSApp.terminate(nil) }.buttonStyle(CommandButton())
                } else {
                    Button("Ask for permission") { Task { await model.requestPermission() } }.buttonStyle(CommandButton())
                }
                Button("Open System Settings") { ScreenPermission.openSystemSettings() }.buttonStyle(LineButton())
            }
            .padding(.top, 6)
        }
        .padding(34)
        .frame(width: 580, alignment: .leading)
        .background(Theme.deck)
        .overlay { CornerMarks(length: 14).stroke(Theme.edge, lineWidth: 1.5) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Webcam bubble options. Saved as metadata in the recording's .webcam.json for an external
/// editor; the bubble is never drawn into either video.
private struct BubbleBlock: View {
    @Binding var bubble: WebcamBubbleSettings
    @State private var open = false

    var body: some View {
        Block("Bubble for other editors") {
            Button { open.toggle() } label: { Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold)).padding(4).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Theme.soft).accessibilityLabel(open ? "Hide these settings" : "Show these settings")
        } content: {
            Text("Only for editing somewhere else. The Directing room places your face by itself.").small()
            if open {
                Menu {
                    Picker("Corner", selection: $bubble.corner) {
                        ForEach(WebcamBubbleSettings.Corner.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline).labelsHidden()
                } label: {
                    MenuFace(text: bubble.corner.label)
                }
                .plainMenu()
                .accessibilityLabel("Corner")
                Choices("Shape", WebcamBubbleSettings.Shape.allCases.map { ($0, $0.label) }, now: bubble.shape) { bubble.shape = $0 }
                HStack(spacing: 12) {
                    Text("Size").foregroundStyle(Theme.soft)
                    Fader(name: "Size", value: bubble.size, range: WebcamBubbleSettings.sizeRange) { bubble.size = $0 }
                    Text("\(Int((bubble.size * 100).rounded()))%").font(Theme.digits(13)).foregroundStyle(Theme.soft)
                }
                Button("Reset") { bubble = WebcamBubbleSettings() }
                    .buttonStyle(LineButton()).help("Bottom right, medium, circle, mirrored")
            }
        }
    }
}

/// Shown after a recording: Direct this recording, Show in Finder, and which files it made.
private struct RecordingSaved: View {
    let recording: RecordingOutputs
    let reveal: () -> Void
    let direct: () -> Void
    @State private var open = false

    private var hasVoice: Bool { recording.webcamHasSound || recording.micAudio != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                StatusLight(name: "Recording saved", state: .ready)
                Spacer()
            }
            HStack(spacing: 10) {
                Button("Direct this recording", action: direct).buttonStyle(CommandButton()).disabled(!hasVoice)
                Button("Show in Finder", action: reveal).buttonStyle(LineButton())
                Button("Its files") { open = true }.buttonStyle(LineButton())
                    .popover(isPresented: $open, arrowEdge: .bottom) { files }
            }
            if !hasVoice {
                Text("It has no voice in it, so it can't be directed. Choose a microphone before you record.").small(Theme.amber)
            }
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 9) {
            fileLine(recording.screen, "Screen video")
            if let url = recording.webcamVideo { fileLine(url, recording.webcamHasSound ? "Webcam video with your voice" : "Webcam video") }
            if let url = recording.webcamInfo { fileLine(url, "Webcam timing, bubble and sound info") }
            if let url = recording.micAudio { fileLine(url, "Your voice") }
            if let url = recording.micInfo { fileLine(url, "Voice timing") }
            if let url = recording.cursorLog { fileLine(url, "Pointer and clicks") }
            Text("They stay as they are, whatever you do in the Directing room.").small()
        }
        .padding(18)
        .frame(width: 360, alignment: .leading)
        .foregroundStyle(Theme.white)
        .background(Theme.deck)
    }

    private func fileLine(_ url: URL, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(what)
            Text(url.lastPathComponent).font(.system(size: 11)).foregroundStyle(Theme.soft)
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }
    }
}
