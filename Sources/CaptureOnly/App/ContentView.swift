import AppKit
import Combine
import SwiftUI

/// Root view of the main window: your projects, a room to record in, one to direct in, and Settings.
struct ContentView: View {
    let studio: Studio
    var tool = DirectingTool.notes
    var page = PostPage.picture
    /// Whether this Mac can turn speech into text by itself, or what is in the way.
    var hearing: @Sendable () async -> Transcriber.Readiness = Transcriber.readiness

    private var projects: ProjectsModel { studio.projects }
    private var recorder: RecorderModel { studio.recorder }
    private var directing: DirectingModel { studio.directing }

    var body: some View {
        GeometryReader { window in
            VStack(spacing: 0) {
                // As high as the title bar, so it lines up with the window's own buttons.
                strip.frame(height: max(28, window.safeAreaInsets.top))
                Hairline()
                switch studio.room {
                case .projects:
                    ProjectsView(model: projects, claude: directing.claude, rooms: rooms) { project in
                        if projects.use(project) { studio.room = .record }
                    } direct: { recording, project in
                        guard projects.use(project) else { return }
                        directing.open(recording)
                        studio.room = .direct
                    } settings: {
                        studio.room = .settings
                    }
                case .record:
                    RecorderView(model: recorder, projects: projects, rooms: rooms) { screen in
                        directing.open(screen: screen)
                        studio.room = .direct
                    }
                case .direct:
                    DirectingView(model: directing, projects: projects, rooms: rooms, tool: tool, page: page)
                case .settings:
                    SettingsView(claude: directing.claude, rooms: rooms, lookForHearing: hearing, stop: directing.stopAsking) { studio.room = .projects }
                }
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .frame(minWidth: 1080, minHeight: 700)
        .background(Theme.void)
        .font(.system(size: 13))
        .foregroundStyle(Theme.white)
        .preferredColorScheme(.dark)
        .tint(Theme.ice)
        .onChange(of: studio.room) { _, now in
            Task {
                // The camera and the screen preview rest while you are anywhere else.
                if now == .record { await recorder.wake() } else { await recorder.rest() }
                if now == .projects { await projects.refresh() }
            }
        }
        .onChange(of: recorder.isBusy) { _, isBusy in if !isBusy { Task { await projects.refresh() } } }
        .onReceive(Self.changes) { _ in
            directing.claude.look()
            if !recorder.isBusy { Task { await projects.refresh() } }
        }
    }

    /// You may have changed something in Finder, or a drive came or went.
    private static let changes = Publishers.MergeMany(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification),
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification),
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification))

    /// The name of the app, and what is ready. Nothing to click up here: this is where you drag the window.
    private var strip: some View {
        ZStack {
            HStack(spacing: 16) {
                Text(Brand.name).font(.system(size: 11, weight: .bold)).tracking(3.4).textCase(.uppercase).padding(.leading, 86)
                Spacer()
                if studio.room == .record {
                    StatusLight(name: "Screen", state: screenLight)
                    StatusLight(name: "Camera", state: recorder.webcamEnabled ? (recorder.webcamRunning ? .ready : .attention) : .off)
                    StatusLight(name: "Microphone", state: recorder.selectedMicrophoneID == nil ? .off : .ready)
                } else {
                    StatusLight(name: "Claude", state: directing.claude.needsYou ? .attention : .ready)
                }
            }
            if studio.room == .direct, let project = directing.project, let recording = directing.recording {
                Text("\(project.name), \(recording.date.formatted(date: .long, time: .shortened))").font(.system(size: 11)).foregroundStyle(Theme.soft)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 520)
            }
        }
        .padding(.trailing, 18)
        .background(Theme.void)
    }

    private var screenLight: StatusLight.State {
        switch recorder.phase {
        case .recording, .saving: .recording
        case .previewing: .ready
        case .needsPermission: .attention
        default: .off
        }
    }

    private var rooms: some View {
        HStack(spacing: 8) {
            Choices("Room", [Studio.Room.projects, .record, .direct].map { ($0, $0.rawValue) }, now: studio.room) { studio.room = $0 }.frame(width: 236)
            Button { studio.room = .settings } label: { Image(systemName: "gearshape") }
                .buttonStyle(LineButton(ink: studio.room == .settings ? Theme.ice : Theme.white, isSquare: true))
                .help("Settings").accessibilityLabel("Settings")
        }
        .disabled(!studio.canLeave)
    }
}
