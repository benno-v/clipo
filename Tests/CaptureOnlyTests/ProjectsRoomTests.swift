import Foundation
import XCTest
@testable import CaptureOnly

/// The Projects room, from an empty Mac to moving everything to another folder. All folders are
/// private temporary ones, and the Bin is a stand-in.
final class ProjectsRoomTests: XCTestCase {
    private var base: URL!
    private var movies: URL { base.appendingPathComponent("Movies/Takes", isDirectory: true) }
    private var earlier: URL { base.appendingPathComponent("Movies/Earlier", isDirectory: true) }
    private var thrownAway: URL { base.appendingPathComponent("Bin", isDirectory: true) }
    private var suite = ""
    private let fm = FileManager.default

    override func setUpWithError() throws {
        base = Project.plain(try RedTeam.makeTempFolder("projects-room"))
        suite = "projects-room-tests-\(UUID().uuidString)"
        try fm.createDirectory(at: thrownAway, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: base)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func names(_ folder: URL) -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []) }
    private func defaults() throws -> UserDefaults { try XCTUnwrap(UserDefaults(suiteName: suite)) }

    /// A bookmark that writes down the folder's path, and reads where that folder is now.
    private final class StandInBookmarks: @unchecked Sendable {
        private let lock = NSLock()
        private var moved: [String: String] = [:]
        func follow(_ old: URL, to new: URL) { lock.withLock { moved[old.path] = new.path } }
        var bookmarks: WorkFolder.Bookmarks {
            .init(make: { Data($0.path.utf8) }, find: { [self] data in
                let path = String(decoding: data, as: UTF8.self)
                return (URL(fileURLWithPath: lock.withLock { moved[path] ?? path }, isDirectory: true), false)
            })
        }
    }

    private let standIn = StandInBookmarks()

    @MainActor
    private func makeModel(bin: Bin? = nil, went: @escaping (Project?) -> Void = { _ in }) async throws -> ProjectsModel {
        let place = thrownAway, defaults = try defaults()
        let model = ProjectsModel(work: WorkFolder(standard: movies, defaults: defaults, bookmarks: standIn.bookmarks),
                                  bin: bin ?? Bin { try FileManager.default.moveItem(at: $0, to: place.appendingPathComponent($0.lastPathComponent)) },
                                  earlier: earlier, defaults: defaults)
        model.went = went
        await model.refresh()
        XCTAssertFalse(model.isReady, "nothing is looked at or tidied before the app says so")
        await model.open()
        XCTAssertTrue(model.isReady)
        return model
    }

    @discardableResult
    private func record(in project: Project) throws -> DirectableRecording {
        let screen = try project.newRecording()
        try Data("screen".utf8).write(to: screen)
        return try XCTUnwrap(DirectableRecording.all(in: screen.deletingLastPathComponent()).first)
    }

    @MainActor
    func testTheFirstProject() async throws {
        let model = try await makeModel()
        XCTAssertNil(model.missing)
        XCTAssertNil(model.earlier)
        XCTAssertNil(model.target)
        XCTAssertEqual(names(base), ["Bin"], "no folder until you need one")

        XCTAssertNil(model.make("  "))
        XCTAssertEqual(model.problem, "Give the project a name first.")
        let project = try XCTUnwrap(model.make("Connect your files"))
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.target, project)
        await model.settle()
        XCTAssertEqual(model.all.map(\.project), [project])
        XCTAssertEqual(project.folder.deletingLastPathComponent().path, movies.path)
        XCTAssertTrue(model.place(of: project.folder).hasSuffix("Connect your files"))
        model.home = base
        XCTAssertEqual(model.place(of: project.folder), "Movies › Takes › Connect your files")
        try record(in: project)
        await model.refresh()
        XCTAssertEqual(model.contents(of: project)?.recordings.count, 1)
        XCTAssertGreaterThan(model.bytes, 0)

        var been: [Project?] = []
        let again = try await makeModel { been.append($0) }
        XCTAssertEqual(again.target, project, "you go on where you were")
        XCTAssertEqual(again.shown, project)
        await again.refresh()
        XCTAssertEqual(been, [project], "the other rooms hear it once")
    }

    @MainActor
    func testTheOrderAndTheNames() async throws {
        let model = try await makeModel()
        for name in ["B", "A", "C"] {
            let project = try XCTUnwrap(model.make(name))
            await model.settle()
            try Data(String(repeating: "x", count: name == "A" ? 9000 : 10).utf8).write(to: project.folder(.shorts).appendingPathComponent("v.mp4"))
            try fm.setAttributes([.creationDate: Date(), .modificationDate: Date()], ofItemAtPath: project.folder.path)
        }
        await model.refresh()
        model.order = .name
        XCTAssertEqual(model.sorted.map(\.project.name), ["A", "B", "C"])
        model.order = .biggest
        XCTAssertEqual(model.sorted.first?.project.name, "A")
        let again = try await makeModel()
        XCTAssertEqual(again.order, .biggest)

        let project = try XCTUnwrap(model.current)
        model.show(project)
        model.rename(project, to: "Chapter 3")
        XCTAssertEqual(model.current?.name, "Chapter 3")
        XCTAssertEqual(model.shown, model.current)
        await model.settle()
        XCTAssertEqual(model.current?.name, "Chapter 3")
        XCTAssertEqual(try defaults().string(forKey: "projects.current"), model.current?.folder.path)

        // The same in Finder: the app no longer knows which one it was, and says so by not choosing.
        try fm.moveItem(at: try XCTUnwrap(model.current).folder, to: movies.appendingPathComponent("Elsewhere"))
        await model.refresh()
        XCTAssertNil(model.current)
        XCTAssertNil(model.shown)
        XCTAssertEqual(Set(model.all.map(\.project.name)), ["A", "B", "Elsewhere"])
    }

    @MainActor
    func testNothingMovesWhileTheAppIsAtWorkInAProject() async throws {
        let model = try await makeModel()
        let first = try XCTUnwrap(model.make("First")), recording = try record(in: first)
        await model.settle()
        let second = try XCTUnwrap(model.make("Second"))
        await model.settle()
        XCTAssertTrue(model.use(first))
        model.whereBusy = { first }
        XCTAssertFalse(model.use(second))
        XCTAssertTrue(try XCTUnwrap(model.problem).contains("“First”"))
        model.show(second)
        XCTAssertEqual(model.shown, second, "looking is fine")
        XCTAssertEqual(model.current, first)
        XCTAssertNil(model.make("Third"))
        model.discard(recording, in: first)
        model.discardRecordings(in: first)
        model.discard(first)
        model.rename(first, to: "Other")
        model.move(recording, from: first, to: second)
        model.move(recording, from: second, to: first)
        model.pick(base)
        await model.settle()
        XCTAssertNil(model.plan)
        XCTAssertEqual(first.recordings, [recording])
        XCTAssertEqual(names(thrownAway), [])
        XCTAssertEqual(names(movies), ["First", "Second"])
        model.discard(second)
        await model.settle()
        XCTAssertEqual(names(movies), ["First"], "another project can go")
    }

    @MainActor
    func testThrowingAway() async throws {
        let model = try await makeModel()
        let project = try XCTUnwrap(model.make("Mine")), recording = try record(in: project)
        await model.settle()
        var closed: [DirectableRecording] = []
        model.letGo = { closed.append($0) }
        model.discard(recording, in: project)
        XCTAssertNotNil(model.busy)
        model.discard(project)
        await model.settle()
        XCTAssertNil(model.busy)
        XCTAssertEqual(closed, [recording], "one thing at a time")
        XCTAssertEqual(model.contents(of: project)?.recordings, [])
        XCTAssertEqual(names(thrownAway).count, 1)
        model.show(project)
        model.discard(project)
        await model.settle()
        XCTAssertNil(model.current)
        XCTAssertNil(model.shown)
        XCTAssertEqual(model.all, [])

        struct Full: LocalizedError { var errorDescription: String? { "The Bin is full." } }
        let stubborn = try await makeModel(bin: Bin { _ in throw Full() })
        let other = try XCTUnwrap(stubborn.make("Other"))
        await stubborn.settle()
        stubborn.discard(other)
        await stubborn.settle()
        XCTAssertEqual(stubborn.problem, "The Bin is full.")
        XCTAssertEqual(stubborn.all.map(\.project), [other])
    }

    @MainActor
    func testEarlierRecordingsAreThereToo() async throws {
        try fm.createDirectory(at: earlier, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: earlier.appendingPathComponent("Recording A.mov"))
        let model = try await makeModel()
        let old = try XCTUnwrap(model.earlier)
        XCTAssertEqual(old.recordings.count, 1)
        XCTAssertEqual(model.all, [])
        model.show(old.project)
        XCTAssertEqual(model.current, old.project)
        XCTAssertNil(model.target, "nothing new goes in there")
        let again = try await makeModel()
        XCTAssertEqual(again.current, old.project)

        let project = try XCTUnwrap(model.make("New"))
        await model.settle()
        model.move(try XCTUnwrap(old.recordings.first).recording, from: old.project, to: project)
        await model.settle()
        XCTAssertNil(model.problem)
        XCTAssertNil(model.earlier, "nothing left to show")
        XCTAssertEqual(model.contents(of: project)?.recordings.count, 1)
    }

    // MARK: The folder you work from

    private func makeFolder(_ name: String) throws -> URL {
        let folder = base.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return Project.plain(folder)
    }

    @MainActor
    func testAnotherFolderWithYourProjects() async throws {
        let model = try await makeModel(), drive = try makeFolder("My drive")
        let one = try XCTUnwrap(model.make("One"))
        try record(in: one)
        await model.settle()
        _ = model.make("Two")
        await model.settle()
        XCTAssertTrue(model.use(one))
        await model.refresh()
        model.pick(drive)
        XCTAssertEqual(model.plan?.projects, 2)
        XCTAssertEqual(model.folder, Project.plain(movies), "nothing happens before you say so")
        model.forgetPlan()
        XCTAssertNil(model.plan)
        model.pick(drive)
        model.carryOut(moving: true)
        await model.settle()
        XCTAssertNil(model.problem)
        XCTAssertNil(model.busy)
        XCTAssertEqual(model.folder, drive)
        XCTAssertFalse(model.isStandard)
        XCTAssertEqual(names(drive), ["One", "Two"])
        XCTAssertEqual(names(movies), [])
        XCTAssertEqual(model.target?.folder.path, drive.path + "/One", "you are still in the same project")
        XCTAssertEqual(model.target?.recordings.count, 1)

        // The next time the app starts, the bookmark lets it in.
        let again = try await makeModel()
        XCTAssertEqual(again.folder, drive)
        XCTAssertEqual(again.target, model.target)

        // After a crash in the middle of moving, the app says where the rest is. Once.
        again.home = base
        try defaults().set(movies.path, forKey: "projects.movingFrom")
        await again.open()
        XCTAssertTrue(try XCTUnwrap(again.problem).contains("Movies › Takes"), again.problem ?? "")
        again.dismissProblem()
        await again.open()
        XCTAssertNil(again.problem)

        // Back to Movies without the projects.
        again.useMovies()
        again.carryOut(moving: false)
        await again.settle()
        XCTAssertTrue(again.isStandard)
        XCTAssertEqual(again.all, [])
        XCTAssertNil(again.current)
        XCTAssertEqual(names(drive), ["One", "Two"])
    }

    /// The app never goes on in another folder by itself, because you would wonder where everything is.
    @MainActor
    func testWhenTheFolderIsGone() async throws {
        let model = try await makeModel(), drive = try makeFolder("My drive"), away = base.appendingPathComponent("My drive, away", isDirectory: true)
        model.pick(drive)
        await model.settle()
        XCTAssertEqual(model.folder, drive, "with nothing to move and nothing to know, it just goes there")
        let project = try XCTUnwrap(model.make("One"))
        await model.settle()

        try fm.moveItem(at: drive, to: away)
        standIn.follow(drive, to: away)
        let gone = try await makeModel()
        XCTAssertTrue(try XCTUnwrap(gone.missing).contains("“My drive”"))
        XCTAssertEqual(gone.all, [])
        XCTAssertNil(gone.current)
        XCTAssertNil(gone.make("Two"))
        XCTAssertNotNil(gone.problem)
        XCTAssertEqual(names(base), ["Bin", "My drive, away"], "no new folder with the old name")

        try fm.moveItem(at: away, to: drive)
        await gone.refresh()
        XCTAssertNil(gone.missing)
        XCTAssertEqual(gone.current, project)

        // You can also point at where it is now.
        try fm.moveItem(at: drive, to: away)
        let lost = try await makeModel()
        lost.pick(away)
        await lost.settle()
        XCTAssertNil(lost.missing)
        XCTAssertEqual(lost.all.map(\.project.name), ["One"])
    }

    @MainActor
    func testFoldersThatCantBeUsed() async throws {
        let model = try await makeModel()
        let project = try XCTUnwrap(model.make("Mine"))
        await model.settle()
        try Data("x".utf8).write(to: base.appendingPathComponent("file"))
        let link = base.appendingPathComponent("link", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: thrownAway)
        for (folder, why) in [(project.folder, "belongs to your project “Mine”"), (project.folder(.clips), "belongs to your project “Mine”"),
                              (base.appendingPathComponent("gone"), "can't save"), (base.appendingPathComponent("file"), "can't save"), (link, "can't save")] {
            model.pick(folder)
            XCTAssertTrue(try XCTUnwrap(model.problem, folder.path).contains(why), model.problem ?? "")
            XCTAssertNil(model.plan)
        }
        XCTAssertEqual(model.folder, Project.plain(movies))
        XCTAssertFalse(names(base).contains { $0.hasPrefix(".") }, "trying a folder leaves nothing behind")
        XCTAssertThrowsError(try WorkFolder.check(RecordingFiles.movies.appendingPathComponent("\(RecordingFiles.legacyAppName)/x")))
        let cloud = try makeFolder("Dropbox/Videos")
        XCTAssertTrue(try XCTUnwrap(WorkFolder.advice(for: cloud).first).contains("uploaded"))
        XCTAssertEqual(WorkFolder.advice(for: thrownAway), [])

        // Other drives, which this Mac may not have.
        let others: [(WritableKeyPath<Drive, Bool>, String)] = [(\.isLocal, "others who can open the folder"), (\.isInside, "gets hold of this drive"),
                                                                (\.hasPermissions, "Everybody who uses this Mac")]
        for (change, words) in others {
            var drive = Drive(of: thrownAway)
            drive[keyPath: change] = false
            XCTAssertEqual(drive.advice.count, 1)
            XCTAssertTrue(try XCTUnwrap(drive.advice.first).contains(words), words)
        }
    }
}
