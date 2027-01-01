import Foundation
import XCTest
@testable import CaptureOnly

/// What the three rooms know about each other. No screen, camera or microphone is used.
@MainActor
final class StudioTests: XCTestCase {
    private var base: URL!
    private var suite = ""
    private let fm = FileManager.default

    private struct NoMicrophones: AudioInputDeviceListing {
        func audioInputDevices() -> [AudioInputDevice] { [] }
    }

    private struct NoClaude: CutWriting {
        var isReady: Bool { false }
        func reply(to prompt: String) async throws -> CutReply { throw CancellationError() }
    }

    override func setUp() async throws {
        base = Project.plain(try RedTeam.makeTempFolder("studio"))
        suite = "studio-tests-\(UUID().uuidString)"
    }

    override func tearDown() async throws {
        try? fm.removeItem(at: base)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func makeStudio() async throws -> Studio {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)), bin = base.appendingPathComponent("Bin", isDirectory: true)
        try? fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let bookmarks = WorkFolder.Bookmarks(make: { Data($0.path.utf8) }, find: { (URL(fileURLWithPath: String(decoding: $0, as: UTF8.self), isDirectory: true), false) })
        let studio = Studio(
            projects: ProjectsModel(work: WorkFolder(standard: base.appendingPathComponent("Movies/Takes"), defaults: defaults, bookmarks: bookmarks),
                                    bin: Bin { try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) },
                                    earlier: base.appendingPathComponent("Movies/Earlier"), defaults: defaults),
            recorder: RecorderModel(micDevices: NoMicrophones(), micPreference: MicrophonePreference(defaults: defaults)),
            directing: DirectingModel(claude: NoClaude(), defaults: defaults, hear: { _, _ in throw Transcriber.Problem.noSound }))
        await studio.projects.open()
        return studio
    }

    private func record(in project: Project) throws -> DirectableRecording {
        let screen = try project.newRecording()
        try Data("screen".utf8).write(to: screen)
        return DirectableRecording.load(screen: screen)
    }

    func testEveryRoomIsInTheSameProject() async throws {
        let old = base.appendingPathComponent("Movies/Earlier", isDirectory: true)
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old.appendingPathComponent("Recording A.mov"))
        let studio = try await makeStudio(), (projects, recorder, directing) = (studio.projects, studio.recorder, studio.directing)
        XCTAssertNil(recorder.project)
        XCTAssertNil(directing.project)
        let project = try XCTUnwrap(projects.make("Mine"))
        XCTAssertEqual(recorder.project, project)
        XCTAssertEqual(directing.project, project)
        let recording = try record(in: project)
        await projects.settle()
        recorder.pretend(.previewing, saved: RecordingOutputs(screen: recording.screen))
        directing.open(recording)

        // Earlier recordings can be directed, but nothing new goes in there.
        projects.use(try XCTUnwrap(projects.earlier).project)
        XCTAssertNil(recorder.project)
        XCTAssertNil(recorder.lastRecording)
        XCTAssertEqual(directing.recordings.count, 1)
        XCTAssertNil(directing.recording, "a recording from another project is closed")

        // The next time, all of them are back where you were.
        projects.use(project)
        let again = try await makeStudio()
        XCTAssertEqual(again.recorder.project, project)
        XCTAssertEqual(again.directing.project, project)
        XCTAssertEqual(again.directing.recordings.map(\.screen.path), [recording.screen.path])
    }

    func testSettings() async throws {
        let studio = try await makeStudio()
        XCTAssertEqual(studio.room, .projects, "nothing looks at the camera or the screen before you go and record")
        studio.directing.goToSettings()
        XCTAssertEqual(studio.room, .settings)
        for phase in [RecorderModel.Phase.recording, .saving] {
            studio.recorder.pretend(phase)
            XCTAssertFalse(studio.canLeave, "you stay where you are while you record")
        }
        studio.recorder.pretend(.stopped)
        XCTAssertTrue(studio.canLeave)
    }

    func testNothingMovesWhileYouRecord() async throws {
        let studio = try await makeStudio(), (projects, recorder) = (studio.projects, studio.recorder)
        let project = try XCTUnwrap(projects.make("Mine"))
        await projects.settle()
        XCTAssertNil(projects.inUse)
        XCTAssertFalse(studio.isBusy)
        for phase in [RecorderModel.Phase.recording, .saving] {
            recorder.pretend(phase)
            XCTAssertEqual(projects.inUse, project)
            XCTAssertTrue(studio.isBusy, "quitting waits")
        }
        XCTAssertNil(projects.make("Another"))
        projects.discard(project)
        await projects.settle()
        XCTAssertEqual(projects.all.map(\.project), [project])
        recorder.pretend(.stopped, problem: "Something went wrong.")
        XCTAssertNil(projects.inUse)
        XCTAssertFalse(studio.isBusy)
        XCTAssertEqual(studio.problems.compactMap { $0 }.first, "Something went wrong.")
    }

    /// A recording that moves or goes away is no longer open anywhere.
    func testARecordingThatGoesAwayIsClosedFirst() async throws {
        let studio = try await makeStudio(), (projects, recorder, directing) = (studio.projects, studio.recorder, studio.directing)
        let project = try XCTUnwrap(projects.make("Mine")), recording = try record(in: project), other = try record(in: project)
        await projects.settle()
        recorder.pretend(.stopped, saved: RecordingOutputs(screen: recording.screen))
        directing.open(recording)
        projects.discard(other, in: project)
        await projects.settle()
        XCTAssertNotNil(recorder.lastRecording)
        XCTAssertEqual(directing.recording, recording, "another one can go")
        projects.discard(recording, in: project)
        await projects.settle()
        XCTAssertNil(recorder.lastRecording)
        XCTAssertNil(directing.recording)
        XCTAssertEqual(directing.stage, .library)
        XCTAssertEqual(projects.contents(of: project)?.recordings, [])
        await studio.finishUp()
    }
}
