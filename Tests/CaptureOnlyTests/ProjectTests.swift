import Foundation
import XCTest
@testable import CaptureOnly

/// Projects as folders: what the app makes, what it leaves alone, and what goes to the Bin. The Bin
/// here is a stand-in, so nothing ends up in the real one.
final class ProjectTests: XCTestCase {
    private var work: URL!
    private var other: URL!
    private var thrownAway: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        work = Project.plain(try RedTeam.makeTempFolder("projects"))
        other = Project.plain(try RedTeam.makeTempFolder("projects-other"))
        thrownAway = Project.plain(try RedTeam.makeTempFolder("projects-bin"))
    }

    override func tearDownWithError() throws {
        for folder in [work, other, thrownAway] { try? fm.removeItem(at: XCTUnwrap(folder)) }
    }

    private var bin: Bin { RedTeam.bin(in: thrownAway) }
    private struct Full: Error {}
    private let brokenBin = Bin { _ in throw Full() }

    private func names(_ folder: URL) -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []) }
    private func text(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
    private func write(_ text: String, _ url: URL) throws { try Data(text.utf8).write(to: url) }
    private func day(_ day: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 9, minute: 5, second: 7))! }

    /// The files of a recording, made up. Returns the recording as the app finds it.
    @discardableResult
    private func record(_ screen: URL, _ file: DirectingFile? = nil) throws -> DirectableRecording {
        try write("screen of \(screen.lastPathComponent)", screen)
        try write("face", WebcamTrackInfo.videoURL(forVideo: screen))
        try write("mouse", CursorLog.url(forVideo: screen))
        try file?.write(forVideo: screen)
        return try XCTUnwrap(DirectableRecording.all(in: screen.deletingLastPathComponent()).first { $0.screen.lastPathComponent == screen.lastPathComponent })
    }

    private func video(_ id: Int, _ format: VideoFormat, _ name: String, music: String? = nil) -> Video {
        Video(id: id, format: format, name: name, cuts: [Cut(id: 1, shots: [Shot(line: "p1", layout: .face)])], music: music.map { Music(track: $0) })
    }

    private let lines = [TakeLine(id: "p1", start: 0, end: 2, words: [SpokenWord(text: "Hello", start: 0.2, end: 0.6)], clicks: [])]

    // MARK: Making and finding

    func testAProjectGetsItsFolders() throws {
        let project = try Project.make("  How to connect / your files ", in: work)
        XCTAssertEqual(project.name, "How to connect your files")
        XCTAssertEqual(names(project.folder), ["Recordings", "Full size", "Shorts", "Ready to post", "Clips", "Music", ".project.json"])
        for part in Project.Part.allCases { XCTAssertEqual(try RedTeam.permissions(project.folder(part)), 0o700, "only you can open it") }
        XCTAssertEqual(try RedTeam.permissions(project.folder), 0o700)
        XCTAssertEqual(try RedTeam.permissions(project.folder.appendingPathComponent(Project.mark)), 0o600)
        XCTAssertEqual(Project.all(in: work), [project])

        let second = try Project.make("How to connect your files", in: work)
        XCTAssertEqual(second.name, "How to connect your files 2", "never into a folder that is there already")
        XCTAssertEqual(Project.all(in: work), [project, second])
        XCTAssertTrue(ProjectContents(of: project).isEmpty)
    }

    func testNamesThatWorkAsAFolder() throws {
        for (typed, name) in [("a/b:c", "a b c"), (" .hidden. ", "hidden"), ("line\nbreak", "line break"), ("Was it \"me\"?", "Was it me"), ("Kürzer & schneller", "Kürzer & schneller"),
                              (String(repeating: "long ", count: 40), String(String(repeating: "long ", count: 12).dropLast()))] {
            XCTAssertEqual(Project.clean(typed), name)
        }
        XCTAssertLessThanOrEqual(Project.clean(String(repeating: "👩‍👩‍👧‍👦", count: 60)).utf8.count, 180)
        for typed in ["", "   ", "..", "/", "\n"] {
            XCTAssertThrowsError(try Project.make(typed, in: work), typed)
        }
        XCTAssertThrowsError(try Project.make("Fine", in: work.appendingPathComponent("gone")))
        XCTAssertEqual(names(work), [])
    }

    /// The folder you work from can be any folder, also one with other things in it.
    func testOtherFoldersAreNeverSeenOrTouched() throws {
        let project = try Project.make("Mine", in: work), photos = work.appendingPathComponent("Photos", isDirectory: true)
        try fm.createDirectory(at: photos, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
        try write("half a film of yours", photos.appendingPathComponent("holiday.partial.mov"))
        try write("yours", work.appendingPathComponent("loose.partial.mov"))
        try fm.createSymbolicLink(at: work.appendingPathComponent("Link"), withDestinationURL: project.folder)
        // The hidden file has to be a real file.
        let trap = work.appendingPathComponent("Trap", isDirectory: true)
        try fm.createDirectory(at: trap, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: trap.appendingPathComponent(Project.mark), withDestinationURL: project.folder.appendingPathComponent(Project.mark))
        XCTAssertEqual(Project.all(in: work), [project])

        Project.tidy(work, bin: bin)
        XCTAssertEqual(names(photos), ["holiday.partial.mov"])
        XCTAssertEqual(try RedTeam.permissions(photos), 0o755)
        XCTAssertEqual(names(work), ["Mine", "Photos", "loose.partial.mov", "Link", "Trap"])
    }

    func testAnotherName() throws {
        let project = try Project.make("First idea", in: work)
        try write("song", project.folder(.music).appendingPathComponent("a.mp3"))
        let better = try project.renamed(to: "Better: idea")
        XCTAssertEqual(better.name, "Better idea")
        XCTAssertEqual(text(better.folder(.music).appendingPathComponent("a.mp3")), "song")
        XCTAssertEqual(try better.renamed(to: "better idea").name, "better idea", "only other capitals")
        XCTAssertEqual(Project.all(in: work).map(\.name), ["better idea"])
        XCTAssertThrowsError(try project.renamed(to: "x"), "it isn't there anymore")

        _ = try Project.make("Taken", in: work)
        let last = try XCTUnwrap(Project.all(in: work).first).renamed(to: "Taken")
        XCTAssertEqual(last.name, "Taken 2")
        XCTAssertEqual(try last.renamed(to: "  "), last)
    }

    // MARK: Recordings and videos

    func testEveryRecordingHasItsOwnFolder() throws {
        let project = try Project.make("Mine", in: work)
        let first = try project.newRecording(at: day(2)), second = try project.newRecording(at: day(2))
        XCTAssertEqual(first.path, project.folder.path + "/Recordings/Recording 2026-12-02 at 09.05.07/Recording 2026-12-02 at 09.05.07.mov")
        XCTAssertEqual(second.lastPathComponent, "Recording 2026-12-02 at 09.05.07 2.mov")
        XCTAssertEqual(try RedTeam.permissions(first.deletingLastPathComponent()), 0o700)
        XCTAssertEqual(project.recordings, [], "nothing has been recorded yet")
        try record(first)
        try record(second)
        let loose = project.folder(.recordings).appendingPathComponent("From my phone.mov")
        try write("phone", loose)
        XCTAssertEqual(Set(project.recordings.map(\.screen.lastPathComponent)), [first.lastPathComponent, second.lastPathComponent, "From my phone.mov"])
        XCTAssertEqual(project.files(of: try XCTUnwrap(project.recordings.first { $0.screen.lastPathComponent == first.lastPathComponent })).count, 3)

        XCTAssertThrowsError(try Project.earlier(in: work).newRecording(), "new ones only go into projects")
        try fm.moveItem(at: project.folder, to: work.appendingPathComponent("Renamed in Finder"))
        XCTAssertThrowsError(try project.newRecording()) { XCTAssertTrue($0.localizedDescription.contains("isn't where it was")) }
        XCTAssertEqual(names(work), ["Renamed in Finder"], "the old folder isn't made again")
    }

    func testFinishedVideosHaveAReadableNameAndAreNeverReplaced() throws {
        let project = try Project.make("Connect your files", in: work), recording = try record(project.newRecording(at: day(3)))
        func name(_ video: Video, _ cut: Int) throws -> String {
            let url = try project.place(for: video, cut: cut, of: recording)
            return url.path.replacingOccurrences(of: project.folder.path + "/", with: "")
        }
        XCTAssertEqual(try name(video(1, .wide, VideoFormat.wide.name), 2), "Full size/Connect your files, cut 2.mp4")
        XCTAssertEqual(try name(video(2, .tall, VideoFormat.tall.name + " 2"), 1), "Shorts/Connect your files 2, cut 1.mp4")
        XCTAssertEqual(try name(video(3, .tall, "The one-minute: setup"), 3), "Shorts/The one-minute setup, cut 3.mp4")
        try write("made before", project.folder(.shorts).appendingPathComponent("The one-minute setup, cut 3.mp4"))
        XCTAssertEqual(try name(video(3, .tall, "The one-minute: setup"), 3), "Shorts/The one-minute setup, cut 3 (2).mp4")

        // Next to recordings from before there were projects, everything stays as it was.
        let old = try record(other.appendingPathComponent("Recording X.mov"))
        XCTAssertEqual(try Project.earlier(in: other).place(for: video(2, .tall, "x"), cut: 4, of: old), other.appendingPathComponent("Recording X.short2.cut4.mp4"))
    }

    func testWhatIsInAProject() throws {
        let project = try Project.make("Mine", in: work)
        try record(project.newRecording(at: day(1)))
        try write("12345", project.folder(.fullSize).appendingPathComponent("Mine, cut 1.mp4"))
        try write("123", project.folder(.shorts).appendingPathComponent("Short, cut 1.mp4"))
        try write("half", project.folder(.shorts).appendingPathComponent("Short, cut 2.partial.mp4"))
        try write("notes", project.folder(.shorts).appendingPathComponent("notes.txt"))
        try write("song", project.folder(.music).appendingPathComponent("My song.mp3"))
        try fm.createSymbolicLink(at: project.folder(.shorts).appendingPathComponent("trap.mp4"), withDestinationURL: other)
        let contents = ProjectContents(of: project)
        XCTAssertEqual(contents.recordings.count, 1)
        XCTAssertEqual(contents.recordings.first?.bytes, "screen of Recording 2026-12-01 at 09.05.07.mov".count + "face".count + "mouse".count)
        XCTAssertEqual(contents.finished(.wide).map(\.name), ["Mine, cut 1"])
        XCTAssertEqual(contents.finished(.tall).map(\.name), ["Short, cut 1"])
        XCTAssertEqual(contents.finished(.wide).first?.bytes, 5)
        XCTAssertEqual(contents.own.map(\.name), ["My song"])
        XCTAssertGreaterThan(contents.bytes, contents.recordings[0].bytes + 5 + 3 + 4, "notes and half videos count too")
    }

    // MARK: The Bin

    func testWhatIsReadyToPost() throws {
        let project = try Project.make("Files", in: work), posts = project.folder(.posts)
        try Data(count: 5000).write(to: project.folder(.fullSize).appendingPathComponent("Files, cut 1.mp4"))
        XCTAssertEqual(ProjectContents(of: project).packages, [])
        let folder = posts.appendingPathComponent("Connect your files", isDirectory: true), picture = folder.appendingPathComponent("2 Substack/Substack thumbnail.jpg")
        try fm.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 5000).write(to: folder.appendingPathComponent("How to connect your files.mp4"))
        try Data(count: 300).write(to: picture)
        // None of these is a folder for a video.
        try write("x", posts.appendingPathComponent("notes.txt"))
        try fm.createDirectory(at: posts.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: posts.appendingPathComponent("elsewhere"), withDestinationURL: other)

        let contents = ProjectContents(of: project), package = try XCTUnwrap(contents.packages.first)
        XCTAssertEqual(contents.packages.map(\.name), ["Connect your files"])
        XCTAssertEqual(package.picture?.path, picture.path, "the first place that has one")
        XCTAssertEqual([package.bytes, package.copied], [300, 5000], "the copy of the video takes no room of its own")
        XCTAssertFalse(contents.isEmpty)
        XCTAssertLessThan(contents.bytes, 6000)
        try project.discard(package, into: bin)
        XCTAssertEqual(names(thrownAway), ["Connect your files"])
        XCTAssertEqual(ProjectContents(of: project).packages, [])
        XCTAssertEqual(names(other), [])
    }

    func testARecordingGoesToTheBinAsOneFolder() throws {
        let project = try Project.make("Mine", in: work), recording = try record(project.newRecording(at: day(1)))
        let film = project.folder(.fullSize).appendingPathComponent("Mine, cut 1.mp4")
        try write("film", film)
        XCTAssertThrowsError(try project.discard(recording, into: brokenBin))
        XCTAssertEqual(project.recordings, [recording], "still there when the Bin can't take it")
        // The question before it says that this goes along.
        XCTAssertTrue(project.hasOwnFolder(recording))
        try write("yours", recording.screen.deletingLastPathComponent().appendingPathComponent("notes.txt"))
        try project.discard(recording, into: bin)
        XCTAssertEqual(project.recordings, [])
        XCTAssertEqual(names(thrownAway), ["Recording 2026-12-01 at 09.05.07"])
        XCTAssertEqual(names(thrownAway.appendingPathComponent("Recording 2026-12-01 at 09.05.07")).count, 4)
        XCTAssertEqual(text(film), "film", "the finished video stays")
        XCTAssertThrowsError(try project.discard(recording, into: bin), "it isn't there anymore")

        try project.discard(XCTUnwrap(ProjectContents(of: project).finished.first), into: bin)
        XCTAssertFalse(fm.fileExists(atPath: film.path))
        try record(project.newRecording(at: day(2)))
        try project.discardRecordings(into: bin)
        XCTAssertEqual(project.recordings, [])
        XCTAssertNoThrow(try record(project.newRecording(at: day(3))), "the folder comes back by itself")
        try project.discard(into: bin)
        XCTAssertEqual(names(work), [])
        XCTAssertEqual(names(thrownAway), ["Recording 2026-12-01 at 09.05.07", "Mine, cut 1.mp4", "Recordings", "Mine"])
    }

    /// Whatever a list in the app says by then, only something in this very project can go.
    func testNothingOutsideTheProjectGoesToTheBin() throws {
        let project = try Project.make("Mine", in: work), next = try Project.make("Next", in: work)
        let outside = other.appendingPathComponent("important.mp4"), beside = try record(next.newRecording(at: day(1)))
        try write("important", outside)
        func finished(_ file: URL) -> ProjectContents.Finished { .init(file: file, format: .tall, name: "x", date: Date(), bytes: 1) }
        let link = project.folder(.shorts).appendingPathComponent("link.mp4")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        for file in [outside, link, project.folder(.shorts).appendingPathComponent("../../Next"), next.folder, work!, project.folder] {
            XCTAssertThrowsError(try project.discard(finished(file), into: bin), file.path)
        }
        XCTAssertThrowsError(try project.discard(beside, into: bin))
        // A folder in the project swapped for a link to somewhere else.
        try fm.removeItem(at: project.folder(.fullSize))
        try fm.createSymbolicLink(at: project.folder(.fullSize), withDestinationURL: other)
        XCTAssertThrowsError(try project.discard(finished(project.folder(.fullSize).appendingPathComponent("important.mp4")), into: bin))
        XCTAssertEqual(ProjectContents(of: project).finished, [])
        XCTAssertEqual(names(thrownAway), [])
        XCTAssertEqual(text(outside), "important")
        XCTAssertEqual(next.recordings, [beside])
        // A project whose hidden file is gone is no longer the app's.
        try fm.removeItem(at: project.folder.appendingPathComponent(Project.mark))
        XCTAssertThrowsError(try project.discard(into: bin))
    }

    // MARK: Earlier recordings

    /// Before there were projects, everything was side by side in one folder.
    private func makeEarlier() throws -> (project: Project, first: DirectableRecording) {
        let old = Project.earlier(in: other)
        for (kind, name, what) in [(OwnFiles.Kind.clip, "desk.mov", "my desk"), (.music, "song.mp3", "my song")] {
            try fm.createDirectory(at: old.folder(kind.part), withIntermediateDirectories: true)
            try write(what, old.folder(kind.part).appendingPathComponent(name))
        }
        let file = DirectingFile(lines: lines, videos: [video(1, .wide, VideoFormat.wide.name, music: "song.mp3"), video(2, .tall, "Quick start", music: "app:drift")],
                                 clips: [Clip(id: "c1", file: "desk.mov", seconds: 3)])
        let first = try record(other.appendingPathComponent("Recording A.mov"), file)
        try record(other.appendingPathComponent("Recording A2.mov"))
        for name in ["Recording A.full1.cut1.mp4", "Recording A.short2.cut3.mp4", "Recording A.cut2.mp4", "Recording A2.cut1.mp4"] { try write(name, other.appendingPathComponent(name)) }
        return (old, first)
    }

    func testEarlierRecordings() throws {
        let (old, first) = try makeEarlier()
        let contents = ProjectContents(of: old)
        XCTAssertEqual(old.name, "Earlier recordings")
        XCTAssertEqual(contents.recordings.count, 2)
        XCTAssertEqual(contents.finished.count, 4)
        XCTAssertEqual(Set(contents.finished.filter { $0.isFrom(first) }.map(\.name)), ["\(VideoFormat.wide.name) 1, cut 1", "\(VideoFormat.tall.name) 2, cut 3", "\(VideoFormat.tall.name) 1, cut 2"])
        XCTAssertEqual(contents.own.count, 2)
        XCTAssertFalse(old.hasOwnFolder(first), "the others next to it stay")
        try old.discard(first, into: bin)
        XCTAssertEqual(names(thrownAway.appendingPathComponent("Recording A")), ["Recording A.mov", "Recording A.webcam.mov", "Recording A.cursor.json", "Recording A.directing.json"])
        XCTAssertTrue(names(other).isSuperset(of: ["Recording A.full1.cut1.mp4", "Recording A.cut2.mp4", "Recording A2.mov"]), "finished videos and other recordings stay")
        // These two never go all at once by accident.
        try old.discardRecordings(into: bin)
        try old.discard(into: bin)
        XCTAssertEqual(old.recordings.count, 1)
    }

    func testAnEarlierRecordingMovesIntoAProject() throws {
        let (old, first) = try makeEarlier(), project = try Project.make("Mine", in: work)
        // The project has another clip with the same name.
        try write("another desk", project.folder(.clips).appendingPathComponent("desk.mov"))
        let screen = try project.take(first, from: old, bin: bin)
        XCTAssertEqual(screen.path, project.folder.path + "/Recordings/Recording A/Recording A.mov")
        XCTAssertEqual(text(screen), "screen of Recording A.mov")
        let file = try XCTUnwrap(DirectingFile.load(forVideo: screen))
        XCTAssertEqual(file.clips.map(\.file), ["desk 2.mov"])
        XCTAssertEqual(text(project.folder(.clips).appendingPathComponent("desk 2.mov")), "my desk")
        XCTAssertEqual(file.videos.map { $0.music?.track }, ["song.mp3", "app:drift"])
        XCTAssertEqual(text(project.folder(.music).appendingPathComponent("song.mp3")), "my song")
        XCTAssertEqual(text(project.folder(.fullSize).appendingPathComponent("Mine, cut 1.mp4")), "Recording A.full1.cut1.mp4")
        XCTAssertEqual(names(project.folder(.shorts)), ["Quick start, cut 3.mp4", "Mine, cut 2.mp4"])
        XCTAssertEqual(old.recordings.map(\.screen.lastPathComponent), ["Recording A2.mov"])
        XCTAssertEqual(ProjectContents(of: old).finished.count, 1)
        XCTAssertEqual(ProjectContents(of: old).own.count, 2, "another recording can need them")
        XCTAssertEqual(names(thrownAway), [])

        // And from one project into the next.
        let next = try Project.make("Next", in: work)
        _ = try next.take(XCTUnwrap(project.recordings.first), from: project, bin: bin)
        XCTAssertEqual(next.recordings.count, 1)
        XCTAssertEqual(names(next.folder(.clips)), ["desk 2.mov"])
        XCTAssertEqual(names(project.folder(.recordings)), [])
        XCTAssertEqual(names(project.folder(.shorts)).count, 2, "a finished video stays in the project it was made in")
    }

    // MARK: Moving

    func testAProjectMovesToAnotherFolder() throws {
        let project = try Project.make("Mine", in: work)
        let recording = try record(project.newRecording(at: day(1)))
        _ = try Project.make("Mine", in: other)
        let (moved, isGone) = try project.moved(to: other, bin: bin)
        XCTAssertTrue(isGone)
        XCTAssertEqual(moved.name, "Mine 2")
        XCTAssertEqual(moved.recordings.map(\.screen.lastPathComponent), [recording.screen.lastPathComponent])
        XCTAssertEqual(names(work), [])
        XCTAssertEqual(names(thrownAway), [], "on the same drive it just moves")
    }

    /// To another drive it is copied first. Only a complete copy counts.
    func testMovingToAnotherDrive() throws {
        let project = try Project.make("Mine", in: work)
        try record(project.newRecording(at: day(1)))
        let new = other.appendingPathComponent("Mine", isDirectory: true)
        XCTAssertTrue(try Project.move(project.folder, to: new, bin: bin, isSameDrive: false))
        XCTAssertEqual(Project.at(new)?.recordings.count, 1)
        XCTAssertEqual(names(work), [])
        XCTAssertEqual(names(thrownAway), ["Mine"], "the old one is in the Bin until you empty it")
        XCTAssertEqual(names(other), ["Mine"])

        let second = other.appendingPathComponent("Second", isDirectory: true)
        XCTAssertFalse(try Project.move(new, to: second, bin: brokenBin, isSameDrive: false))
        XCTAssertEqual(names(other), ["Mine", "Second"], "both are there when the Bin can't take the old one")
        XCTAssertThrowsError(try Project.move(other.appendingPathComponent("gone"), to: other.appendingPathComponent("Third"), bin: bin, isSameDrive: false))
        XCTAssertEqual(names(other), ["Mine", "Second"], "no half copy stays behind")
    }

    func testTidyingAfterACrash() throws {
        let project = try Project.make("Mine", in: work)
        let kept = try record(project.newRecording(at: day(1))), crashed = try project.newRecording(at: day(2))
        try write("half", RecordingFiles.partialURL(for: crashed))
        XCTAssertEqual(project.unfinished.map(\.whole.path), [crashed.path])
        try write("half", project.folder(.shorts).appendingPathComponent(Project.hidden(ending: ".mp4")))
        try write("half", project.folder(.clips).appendingPathComponent(Project.hidden()))
        for folder in [work!, project.folder(.recordings)] {
            try fm.createDirectory(at: folder.appendingPathComponent(Project.hidden()), withIntermediateDirectories: false)
        }
        try write("yours", work.appendingPathComponent(".something.moving"))
        try write("yours", project.folder(.shorts).appendingPathComponent("yours.partial.mp4"))
        try write("yours", project.folder(.clips).appendingPathComponent("yours.partial.mov"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: project.folder.path)
        Project.tidy(work, bin: bin)
        XCTAssertEqual(names(work), ["Mine", ".something.moving"])
        XCTAssertEqual(names(thrownAway), [RecordingFiles.partialURL(for: crashed).lastPathComponent], "half a recording isn't deleted for good")
        XCTAssertEqual(names(project.folder(.recordings)), [kept.screen.deletingPathExtension().lastPathComponent])
        XCTAssertEqual(names(project.folder(.shorts)), ["yours.partial.mp4"], "a file that you put there yourself stays, whatever it is called")
        XCTAssertEqual(names(project.folder(.clips)), ["yours.partial.mov"])
        XCTAssertEqual(project.recordings, [kept])
        XCTAssertEqual(try RedTeam.permissions(project.folder), 0o700)
    }
}
