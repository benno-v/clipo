import Observation

/// The three rooms and Settings, which one you are in, and what they need to know about each other.
@MainActor
@Observable
final class Studio {
    enum Room: String { case projects = "Projects", record = "Record", direct = "Direct", settings = "Settings" }

    let projects: ProjectsModel
    let recorder: RecorderModel
    let directing: DirectingModel
    /// The app starts with your projects, so the camera and the screen are only looked at once you go and record.
    var room: Room

    init(projects: ProjectsModel = ProjectsModel(), recorder: RecorderModel = RecorderModel(), directing: DirectingModel = DirectingModel(),
         room: Room = .projects) {
        self.projects = projects
        self.recorder = recorder
        self.directing = directing
        self.room = room
        projects.whereBusy = {
            if recorder.isBusy { return recorder.project }
            return directing.isBusy || directing.adding > 0 ? directing.project : directing.posting.whereBusy
        }
        projects.went = { project in
            recorder.project = project.flatMap { $0.isEarlier ? nil : $0 }
            directing.use(project)
        }
        projects.letGo = { recording in
            recorder.forget(recording)
            if directing.recording?.screen.path == recording.screen.path { directing.close() }
        }
        directing.goToSettings = { [weak self] in self?.room = .settings }
        projects.went(projects.current)
        directing.claude.look()
    }

    /// You stay where you are while you record, and while whole projects are being moved.
    var canLeave: Bool { !recorder.isBusy && projects.busy == nil }

    /// True while quitting would cost you something.
    var isBusy: Bool { recorder.isBusy || projects.busy != nil || directing.exportProgress != nil || directing.posting.whereBusy != nil }

    /// What the rooms have to tell you.
    var problems: [String?] { [recorder.errorMessage, projects.problem, directing.problem, directing.posting.problem] }

    /// Before the app quits: saves a running recording, and waits for files that are being moved, for a
    /// video that is being made and for the folder that it goes in.
    func finishUp() async {
        await recorder.finishUp()
        await projects.settle()
        await directing.finishUp()
    }
}
