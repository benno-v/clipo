import AppKit
@preconcurrency import AVFoundation
import CoreImage
import SwiftUI
import XCTest
@testable import CaptureOnly

/// Pictures for a person to look at: every kind of shot, and every screen of the app. Off unless
/// asked for:
///
///     CAPTURE_ONLY_STILLS=<folder> swift test --filter PictureTests
///
/// Everything in them is made up, also the person: the photos are made with AI (see
/// docs/assets/README.md). No screen, camera, microphone or real recording is used, and Claude isn't
/// asked anything.
@MainActor
final class PictureTests: XCTestCase {
    private var out: URL!
    private var folder: URL!
    private let fm = FileManager.default

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_ONLY_STILLS"] else { throw XCTSkip("only when asked for") }
        out = URL(fileURLWithPath: path, isDirectory: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        folder = try RedTeam.makeTempFolder("pictures")
    }

    override func tearDown() async throws {
        if let folder { try? fm.removeItem(at: folder) }
    }

    private func words(_ text: String, from start: Double, to end: Double) -> [SpokenWord] {
        WordMaker.words(in: text, start: start, end: end)
    }

    // MARK: Shots

    private struct Still {
        var timeline: CutTimeline
        var t: Double
        var look = Look()
    }

    /// Every kind of shot in both shapes, on sheets that are quick to look through.
    func testStills() throws {
        let screen = try picture(FakeScreen(), size: MadeUp.screen, scale: 2), face = try picture(photo("presenter"), size: MadeUp.face)
        let clip = try picture(photo("desk"), size: MadeUp.face)
        var mouse = MouseTrack()
        let there = TakeClick(t: 12, x: MadeUp.button.x, y: MadeUp.button.y)
        mouse.samples = [TakeClick(t: 0, x: 0.2, y: 0.8), TakeClick(t: 9, x: 0.6, y: 0.6), there]

        let said = "So you open settings and then you pick connectors right here"
        func line(_ id: String, _ start: Double, clicks: [TakeClick] = []) -> TakeLine {
            TakeLine(id: id, start: start, end: start + 5, words: words(said + " " + said, from: start, to: start + 4.8), clicks: clicks)
        }
        let lines = [line("p1", 0), line("p2", 5), line("p3", 10, clicks: [there]), line("p4", 15, clicks: [TakeClick(t: 17, x: 0.24, y: 0.1)]),
                     Clip(id: "c1", file: "a.mov", seconds: 6).line]
        func shot(_ id: String, _ layout: ShotLayout, zoom: Bool = false, title: String = "", chapter: String = "") -> Shot {
            Shot(line: id, layout: layout, zoom: zoom, title: title, chapter: chapter)
        }
        func drawing(_ art: Broll.Art, _ title: String, _ items: [String] = []) -> Broll {
            Broll(line: "p2", kind: .graphic, idea: "x", art: art, title: title, items: items, use: true)
        }

        /// Draws them with the code that makes the finished video.
        func sheet(_ name: String, _ stills: [Still], columns: Int, width: Double) throws {
            let size = try XCTUnwrap(stills.first).timeline.format.size, scale = width / size.width, gap = 12.0
            let cell = CGSize(width: width + gap, height: size.height * scale + gap), rows = (stills.count + columns - 1) / columns
            let whole = CGRect(x: 0, y: 0, width: Double(columns) * cell.width + gap, height: Double(rows) * cell.height + gap)
            var page = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.33)).cropped(to: whole)
            for (i, still) in stills.enumerated() {
                var timeline = still.timeline
                timeline.makeWay(screen: CGSize(width: MadeUp.screen.width * 2, height: MadeUp.screen.height * 2), across: MadeUp.screen.width)
                let index = try XCTUnwrap(timeline.index(at: still.t)), now = timeline.shots[index], old = timeline.before(index)
                var made: CVPixelBuffer?
                CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
                let buffer = try XCTUnwrap(made)
                FrameRenderer(mouse: mouse, mirror: true, look: still.look)
                    .draw(timeline, index, at: still.t, .init(screen: now.showsScreen || old?.showsScreen == true ? screen : nil,
                                                              face: now.showsFace || old?.showsFace == true ? face : nil, clip: now.clip.isEmpty ? nil : clip), into: buffer)
                let place = CGAffineTransform(translationX: gap + Double(i % columns) * cell.width, y: whole.height - Double(i / columns + 1) * cell.height)
                page = CIImage(cvPixelBuffer: buffer).transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
                    .transformed(by: place).composited(over: page)
            }
            try save(page, as: "sheet-\(name)")
        }

        for format in VideoFormat.allCases {
            let (columns, width) = format == .wide ? (3, 800.0) : (6, 400.0)
            func still(_ shots: [Shot], _ t: Double, _ broll: [Broll] = [], look: Look = Look(), hasFace: Bool = true) -> Still {
                Still(timeline: CutTimeline(cut: Cut(id: 1, shots: shots, broll: broll), lines: lines, format: format, hasFace: hasFace, look: look), t: t, look: look)
            }
            try sheet("\(format.rawValue)-1-layouts", [
                still([shot("p1", .face)], 3), still([shot("p3", .screen)], 1), still([shot("p3", .screen, zoom: true)], 2.3),
                still([shot("p3", .split)], 2.1), still([shot("p3", .split, zoom: true)], 2.1), still([shot("p3", .alone)], 2.1),
                still([shot("p1", .face), shot("p3", .screen)], 5.2), still([shot("p3", .screen), shot("p2", .split)], 5.2),
                still([shot("p3", .screen)], 2.1, [Broll(line: "p3", kind: .closeup, idea: "x", use: true)]),
                still([shot("c1", .face)], 1), still([shot("p3", .screen)], 2.1, hasFace: false),
                still([shot("p2", .face)], 1, [Broll(line: "p2", kind: .film, idea: "Your hand closing a folder marked private, on your desk.", use: true)]),
            ], columns: columns, width: width)

            let drawings: [(Broll, Double)] = [
                (drawing(.words, "It remembers so you don't have to"), 9.2), (drawing(.list, "Three things it needs", ["Install the app", "Sign in", "Ask your first question"]), 9.2),
                (drawing(.before, "Stop doing this", ["Copy and paste", "Explain it again", "Set it up once"]), 9.2),
                (drawing(.gather, "Everything in one place", ["Your notes", "Your files", "Your calendar", "One project"]), 9.2),
                (drawing(.number, "Saved every week", ["3 hours"]), 9.2), (drawing(.flow, "How a connector works", ["Pick the app", "Sign in there", "Allow access", "Ask Claude"]), 9.2),
                (drawing(.typing, "Try this prompt", ["Read my last ten emails and list every one that still needs an answer from me today"]), 7.4),
                (drawing(.number, "Saved every week", ["3 hours"]), 5.6), (drawing(.gather, "Everything in one place", ["Your notes", "Your files", "Your calendar", "One project"]), 8.1),
            ]
            for (name, layout) in [("2-drawings", ShotLayout.face), ("3-drawings-beside", .split)] {
                try sheet("\(format.rawValue)-\(name)", drawings.map { still([shot("p1", layout), shot("p2", layout)], $1, [$0]) }, columns: columns, width: width)
            }

            var titles: [Still] = []
            for style in Look.Titles.allCases {
                let look = Look(captions: style == .punch ? .block : (style == .quiet ? .clean : .plate), titles: style, accent: style == .punch ? .amber : .ice,
                                name: MadeUp.name, role: MadeUp.role)
                titles += [still([shot("p1", .face, title: "Give Claude your whole desk")], 2.2, look: look), still([shot("p3", .screen, title: "Set up connectors once")], 2.2, look: look),
                           still([shot("p1", .face), shot("p3", .screen, title: "Open the settings")], 7, look: look),
                           still([shot("p1", .face), shot("p4", .screen, title: "Open the settings")], 7, look: look),
                           still([shot("p1", .face, chapter: "Why bother"), shot("p2", .face, chapter: "Set up the project")], 7, look: look),
                           still([shot("p1", .face)], 3, look: look), still([shot("p1", .face, title: "Give Claude your whole desk")], 0.5, look: look),
                           still([shot("p3", .screen, zoom: true)], 2.3, look: look)]
            }
            try sheet("\(format.rawValue)-4-titles", titles, columns: format == .wide ? 4 : 8, width: width)
        }

        let fonts = (Lettering.own + Lettering.installed).map(\.id)
        try sheet("5-fonts", fonts.map { font in
            Still(timeline: CutTimeline(cut: Cut(id: 1, shots: [Shot(line: "p1", layout: .face, title: "Give Claude your desk")]), lines: lines, format: .wide, hasFace: true,
                                        look: Look(font: font, titles: .punch, titlesMatch: true)), t: 2.2, look: Look(font: font, titles: .punch, titlesMatch: true))
        }, columns: 5, width: 480)
        print("fonts: \(Lettering.installed.map(\.name).joined(separator: ", ")). All: \(Lettering.families.count)")
    }

    /// Thumbnails in all three looks and for every place: with somebody who is cut out, without a camera, and when the
    /// Mac can't cut anybody out.
    func testThumbnails() throws {
        let whole = try image(FakeScreen(), size: MadeUp.screen, scale: 2), photo = try image(photo("presenter"), size: MadeUp.face)
        let part = GoodFrames.part(of: CGSize(width: whole.width, height: whole.height), around: MadeUp.button, across: MadeUp.screen.width)
        let screen = try XCTUnwrap(whole.cropping(to: part)), face = try XCTUnwrap(GoodFrames.you(in: photo, mirror: true))
        var card = face
        card.person = nil
        print("The head in \(photo.width) x \(photo.height): \(face.head), cut out: \(face.person != nil)")
        let cases: [(name: String, parts: Thumbnail.Parts, words: String, look: Look)] = [
            ("1-cut-out", .init(face: face, screen: screen), "Claude reads your files", Look()),
            ("2-no-camera", .init(face: nil, screen: screen), "Ask it like a colleague", Look(accent: .amber)),
            ("3-not-cut-out", .init(face: card, screen: screen), "One minute, once", Look(accent: .coral)),
            ("4-one-word", .init(face: face, screen: screen), "Finally", Look(accent: .ice)),
        ]
        for (name, parts, words, look) in cases {
            for format in VideoFormat.allCases {
                var page = CIImage.empty(), x = 0.0
                for role in PostFolder.Role.pictures {
                    let size = Thumbnail.size(role, format), high = 420.0, wide = (high * size.width / size.height).rounded()
                    for (row, design) in Post.Picture.Design.allCases.enumerated() {
                        let made = try XCTUnwrap(Thumbnail.draw(Post.Picture(design: design, words: words), parts, look: look, size: CGSize(width: wide, height: high)))
                        page = CIImage(cgImage: made).transformed(by: CGAffineTransform(translationX: x, y: -Double(row) * (high + 12))).composited(over: page)
                    }
                    x += wide + 12
                }
                try save(page.composited(over: CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.33)).cropped(to: page.extent)), as: "thumbnails-\(format.rawValue)-\(name)")
            }
        }
        // One the way it goes into the folder, and how long that takes.
        for design in Post.Picture.Design.allCases {
            let began = Date(), made = try XCTUnwrap(Thumbnail.draw(Post.Picture(design: design, words: "Claude reads your files"), cases[0].parts, look: Look(), size: Thumbnail.size(.youTubePicture, .wide)))
            let data = try XCTUnwrap(Thumbnail.jpeg(made))
            print("\(design): \(data.count / 1000) KB in \(String(format: "%.2f", Date().timeIntervalSince(began))) s")
            try data.write(to: out.appendingPathComponent("thumbnail-\(design.rawValue).jpg"))
        }
    }

    // MARK: Screens

    /// Never answers, so a picture can show Claude at work.
    private struct SlowClaude: CutWriting {
        let isReady: Bool
        func reply(to prompt: String) async throws -> CutReply {
            try await Task.sleep(for: .seconds(600))
            throw CancellationError()
        }
    }

    /// Somebody signed out of Claude Code.
    private struct BrokenClaude: CutWriting {
        let isReady = true
        func reply(to prompt: String) async throws -> CutReply { throw ClaudeConnector.Problem.silent("Not logged in. Please run /login") }
    }

    /// Settings of its own, so nothing on this Mac changes.
    private func makeDefaults(isChecked: Bool = true) throws -> UserDefaults {
        let suite = "pictures-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        if isChecked { defaults.set(Date(), forKey: "claude.answered.code") }
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    private func room(ready: Bool = true, _ defaults: UserDefaults, in project: Project?, hear: DirectingModel.Hearing? = nil) -> DirectingModel {
        guard let hear else { return DirectingModel(claude: SlowClaude(isReady: ready), defaults: defaults, project: project) }
        return DirectingModel(claude: SlowClaude(isReady: ready), defaults: defaults, project: project, hear: hear)
    }

    /// Projects in a made-up Movies folder, on a made-up drive.
    private func makeProjects(_ defaults: UserDefaults) async -> ProjectsModel {
        let bookmarks = WorkFolder.Bookmarks(make: { Data($0.path.utf8) }, find: { (URL(fileURLWithPath: String(decoding: $0, as: UTF8.self), isDirectory: true), false) })
        let projects = ProjectsModel(work: WorkFolder(standard: folder.appendingPathComponent("Movies/\(Brand.name)"), defaults: defaults, bookmarks: bookmarks),
                                     bin: Bin { _ in }, earlier: folder.appendingPathComponent("Movies/CaptureOnly"), defaults: defaults, room: { _ in 214_000_000_000 })
        projects.home = folder
        await projects.open()
        return projects
    }

    /// The date is in the name of a recording.
    private func moment(_ text: String) throws -> Date { try XCTUnwrap(Project.date(in: text)) }

    /// A file that looks big but takes no room, so the sizes look like those of real recordings.
    private func addWeight(_ gigabytes: Double, to file: URL) throws {
        XCTAssertTrue(fm.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(gigabytes * 1e9))
        try handle.close()
    }

    /// Copies a recording into another project, as if it was made there.
    private func copy(_ recording: DirectableRecording, to project: Project, at date: Date, gigabytes: Double) throws {
        let screen = try project.newRecording(at: date), old = recording.screen.deletingPathExtension().lastPathComponent
        for file in try fm.contentsOfDirectory(at: recording.screen.deletingLastPathComponent(), includingPropertiesForKeys: nil) where file.lastPathComponent.hasPrefix(old + ".") {
            let name = screen.deletingPathExtension().lastPathComponent + file.lastPathComponent.dropFirst(old.count)
            try fm.copyItem(at: file, to: screen.deletingLastPathComponent().appendingPathComponent(name))
        }
        try addWeight(gigabytes, to: RecordingFiles.companionURL(forVideo: screen, suffix: ".weight"))
    }

    func testProjectsRoom() async throws {
        let defaults = try makeDefaults(), projects = await makeProjects(defaults)
        let recorder = RecorderModel(micDevices: MadeUpMicrophones(), micPreference: MicrophonePreference(defaults: defaults))
        func shoot(_ name: String, size: CGSize = MadeUp.window) async throws {
            try await self.shoot("projects-\(name)", ContentView(studio: Studio(projects: projects, recorder: recorder, directing: room(defaults, in: nil))), size: size)
        }
        try await shoot("1-empty")
        try await self.shoot("projects-2-name", NameSheet(title: "A new project", button: "Make the project", name: "", done: { _ in }))

        /// Somebody in front of the camera, with something on the screen.
        func record(_ person: String, _ screen: some View) async throws -> DirectableRecording {
            let scratch = try RedTeam.makeTempFolder("scratch")
            addTeardownBlock { try? FileManager.default.removeItem(at: scratch) }
            return try await MadeUpRecording.make(in: scratch, seconds: 3, screenSeconds: 3, pictures: .init(screen: try picture(screen, size: MadeUp.screen, scale: 2), face: try picture(photo(person), size: MadeUp.face)))
        }
        let one = try await record("presenter", FakeScreen()), two = try await record("presenter-2", FakeBoard.plan)
        let week = try await record("presenter", FakeBoard.week), before = try await record("presenter-2", FakeScreen())

        let plans: [(name: String, recordings: [(DirectableRecording, String, Double)], videos: [String])] = [
            ("How I plan my week with Claude", [(week, "2026-12-19 at 10.12.40", 6.2)], ["Full size/Plan your week, cut 4.mp4", "Shorts/The two-minute plan, cut 2.mp4", "Shorts/Ask it on Monday, cut 1.mp4"]),
            ("Claude for project managers", [(one, "2026-12-22 at 14.30.05", 3.4), (two, "2026-12-22 at 15.02.11", 4.1)], ["Full size/Status reports in five minutes, cut 6.mp4"]),
            ("Connect your files to Claude", [(one, "2026-12-29 at 15.04.05", 2.6)], []),
        ]
        for plan in plans {
            let project = try XCTUnwrap(projects.make(plan.name))
            await projects.settle()
            for (recording, date, gigabytes) in plan.recordings { try copy(recording, to: project, at: moment(date), gigabytes: gigabytes) }
            for (i, video) in plan.videos.enumerated() {
                let file = project.folder.appendingPathComponent(video)
                try fm.copyItem(at: one.screen, to: file)
                try fm.setAttributes([.creationDate: moment(plan.recordings[0].1).addingTimeInterval(Double(i + 1) * 5000)], ofItemAtPath: file.path)
            }
        }
        // Two from before there were projects.
        let earlier = folder.appendingPathComponent("Movies/CaptureOnly", isDirectory: true)
        try fm.createDirectory(at: earlier, withIntermediateDirectories: true)
        // Everything to post one of them.
        let week1 = try XCTUnwrap(projects.all.first { $0.project.name == plans[0].name }?.project), package = week1.folder(.posts).appendingPathComponent("Plan your week with Claude", isDirectory: true)
        try fm.createDirectory(at: package.appendingPathComponent("1 YouTube"), withIntermediateDirectories: true)
        let screen = try image(FakeBoard.week, size: MadeUp.screen), face = GoodFrames.you(in: try image(photo("presenter"), size: MadeUp.face), mirror: true)
        let thumbnail = try XCTUnwrap(Thumbnail.draw(Post.Picture(design: .window, words: "Plan it on Monday"), .init(face: face, screen: screen), look: Look(), size: CGSize(width: 1280, height: 720)))
        try XCTUnwrap(Thumbnail.jpeg(thumbnail)).write(to: package.appendingPathComponent("1 YouTube/YouTube thumbnail.jpg"))
        for name in ["Recording 2026-12-12 at 09.15.00", "Recording 2026-12-14 at 16.40.21"] {
            try fm.copyItem(at: before.screen, to: earlier.appendingPathComponent("\(name).mov"))
            try fm.copyItem(at: try XCTUnwrap(before.webcam), to: earlier.appendingPathComponent("\(name).webcam.mov"))
            try addWeight(1.7, to: earlier.appendingPathComponent("\(name).weight"))
        }
        await projects.refresh()
        XCTAssertNil(projects.problem)
        projects.show(nil)
        try await shoot("3-list")
        try await shoot("4-small", size: MadeUp.smallWindow)
        projects.show(projects.all.first { $0.recordings.count == 2 }?.project)
        try await shoot("5-page")
        projects.show(week1)
        try await shoot("5-page-with-posts", size: CGSize(width: 1320, height: 1080))
        projects.show(projects.earlier?.project)
        try await shoot("6-earlier")

        // Going to another folder. What there is to know about a synced one is shown too.
        let cloud = folder.appendingPathComponent("Dropbox/Videos", isDirectory: true)
        try fm.createDirectory(at: cloud, withIntermediateDirectories: true)
        projects.show(nil)
        projects.pick(cloud)
        let plan = try XCTUnwrap(projects.plan)
        try await self.shoot("projects-7-other-folder", PlanSheet(model: projects, plan: plan))
        projects.carryOut(moving: false)
        await projects.settle()
        try fm.removeItem(at: cloud)
        await projects.refresh()
        try await shoot("8-folder-gone")
    }

    func testRecordRoom() async throws {
        let defaults = try makeDefaults(), projects = await makeProjects(defaults)
        let recorder = RecorderModel(micDevices: MadeUpMicrophones(), micPreference: MicrophonePreference(defaults: defaults))
        let live = try image(FakeScreen(), size: MadeUp.screen)
        func shoot(_ name: String, size: CGSize = MadeUp.window, video: CGImage? = nil) async throws {
            let studio = Studio(projects: projects, recorder: recorder, directing: room(defaults, in: projects.current), room: .record)
            try await self.shoot("record-\(name)", ContentView(studio: studio), size: size, video: video)
        }
        recorder.pretend(.stopped)
        try await shoot("0-no-project")
        projects.make("Connect your files to Claude")
        await projects.settle()
        recorder.pretend(.needsPermission)
        try await shoot("1-permission")
        recorder.selectedMicrophoneID = "a"
        recorder.pretend(.previewing, webcam: true)
        // The app now finds out that a test has no camera and no microphone. Pretend again after that.
        try await Task.sleep(for: .milliseconds(300))
        recorder.pretend(.previewing, webcam: true)
        try await shoot("2-ready", video: live)
        recorder.pretend(.recording, webcam: true)
        try await shoot("3-recording", video: live)
        var saved = RecordingOutputs(screen: folder.appendingPathComponent("Recording 2026-12-29 at 15.04.05.mov"))
        saved.webcamVideo = WebcamTrackInfo.videoURL(forVideo: saved.screen)
        saved.webcamHasSound = true
        saved.webcamInfo = WebcamTrackInfo.url(forVideo: saved.screen)
        saved.cursorLog = CursorLog.url(forVideo: saved.screen)
        recorder.pretend(.previewing, webcam: true, saved: saved)
        try await shoot("4-saved", video: live)
        recorder.pretend(.stopped)
        recorder.selectedMicrophoneID = nil
        recorder.pretend(.recording)
        try await shoot("5-no-sound", size: MadeUp.smallWindow, video: live)
        recorder.pretend(.stopped, problem: RecorderModel.stoppedEarlyMessage)
        try await shoot("6-problem")
    }

    func testDirectingRoom() async throws {
        let defaults = try makeDefaults(), projects = await makeProjects(defaults)
        let recorder = RecorderModel(micDevices: MadeUpMicrophones(), micPreference: MicrophonePreference(defaults: defaults))
        recorder.pretend(.stopped)
        func shoot(_ name: String, _ model: DirectingModel, _ tool: DirectingTool = .notes, size: CGSize = MadeUp.window, video: CGImage? = nil) async throws {
            let studio = Studio(projects: projects, recorder: recorder, directing: model, room: .direct)
            try await self.shoot("direct-\(name)", ContentView(studio: studio, tool: tool), size: size, video: video)
        }
        try await shoot("01-empty", room(ready: false, defaults, in: nil))
        let project = try XCTUnwrap(projects.make("Connect your files to Claude"))
        await projects.settle()

        let recording = try await makeTake(in: project)

        // The first time: what are we making?
        let first = room(defaults, in: project, hear: { _, progress in
            progress(0.42)
            try await Task.sleep(for: .seconds(600))
            return []
        })
        first.open(recording)
        try await Task.sleep(for: .milliseconds(300))
        try await shoot("03-what-to-make", first)
        first.close()
        for (name, problem) in [("not-asked", .notAsked), ("not-allowed", .notAllowed), ("no-dictation", .noDictation)] as [(String, Transcriber.Problem)] {
            let refused = room(defaults, in: project, hear: { _, _ in throw problem })
            refused.open(recording)
            try await Task.sleep(for: .milliseconds(300))
            try await shoot("04-\(name)", refused)
            refused.close()
        }

        // One recording with a full-size video and two shorts, one clip of your own, and one recording that hasn't been opened yet.
        let other = try RedTeam.makeTempFolder("clip")
        defer { try? fm.removeItem(at: other) }
        let film = try await MadeUpRecording.make(in: other, pictures: .init(screen: try picture(photo("desk"), size: MadeUp.face), face: try picture(photo("presenter"), size: MadeUp.face)))
        let original = other.appendingPathComponent("My desk.mov")
        try fm.moveItem(at: film.screen, to: original)
        XCTAssertEqual(try OwnFiles.add(original, as: .clip, in: project), "My desk.mov")
        try copy(recording, to: project, at: moment("2026-12-28 at 11.20.44"), gigabytes: 1.9)
        try addWeight(2.6, to: RecordingFiles.companionURL(forVideo: recording.screen, suffix: ".weight"))
        try Take.file.write(forVideo: recording.screen)
        try await shoot("02-recordings", room(ready: false, defaults, in: project))

        defaults.set(["Get to the point fast", "Calm, never shouty"], forKey: "directing.taste")
        let model = room(defaults, in: project)
        model.open(recording)
        try await wait(for: model)
        XCTAssertEqual(model.cuts.count, 3)
        func go(to line: String, _ later: Double) async throws -> CGImage {
            model.seek(to: try XCTUnwrap(model.timeline?.shots.first { $0.line.id == line }).start + later)
            return try await playerPicture(model)
        }
        // The picture that the guides open with: a person beside the screen, with a sign and a caption.
        var frame = try await go(to: "p10", 2.2)
        try save(CIImage(cgImage: frame), as: "frame-full-size")
        try await shoot("05-notes", model, .notes, video: frame)
        frame = try await go(to: "p7", 2)
        try await shoot("06-moment", model, .moment, video: frame)
        try await shoot("07-pictures", model, .pictures, video: frame)
        try await shoot("08-style", model, .style, video: frame)
        try await shoot("09-small", model, .notes, size: MadeUp.smallWindow, video: frame)
        frame = try await go(to: "p2", 2)
        try await shoot("10-big", model, .style, size: CGSize(width: 1800, height: 1130), video: frame)
        frame = try await go(to: "p3", 2.2)
        try await shoot("11-tall-window", model, .moment, size: CGSize(width: 1280, height: 1500), video: frame)
        model.addNote("The opening is still a bit slow")
        model.makeNextCut()
        XCTAssertEqual(model.work, .cutting)
        try await shoot("12-claude-is-busy", model, .notes, video: frame)
        model.stopAsking()

        model.show(video: 2)
        try await wait(for: model)
        frame = try await go(to: "p8", 2.25)
        try save(CIImage(cgImage: frame), as: "frame-short")
        try await shoot("13-short", model, .notes, video: frame)
        frame = try await go(to: "p5", 2.6)
        try await shoot("14-short-moment", model, .moment, video: frame)
        try await shoot("15-short-small", model, .style, size: MadeUp.smallWindow, video: frame)

        // The real videos, start to finish, and moments from each.
        for (id, name) in [(1, "wide"), (2, "tall")] {
            model.show(video: id)
            try await wait(for: model)
            let began = Date()
            model.export()
            for _ in 0..<3000 where model.exportProgress != nil { try await Task.sleep(for: .milliseconds(100)) }
            XCTAssertNil(model.problem)
            let video = try XCTUnwrap(model.exported)
            XCTAssertEqual(model.exportedPlace, "It's in this project, under \(id == 1 ? "Full size" : "Shorts")")
            print("\(video.lastPathComponent): \(Int(model.duration)) s of video made in \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
            try await moments(of: video, name)
            guard id == 1 else { continue }
            frame = try await go(to: "p7", 2)
            try await shoot("16-finished", model, .notes, video: frame)
        }
        model.close()

        // The project with everything in it.
        await projects.refresh()
        projects.show(project)
        let studio = Studio(projects: projects, recorder: recorder, directing: model)
        try await self.shoot("projects-9-finished", ContentView(studio: studio), size: CGSize(width: 1320, height: 1000))
    }

    /// The last step: everything to post a video, from before you press the button to what is in the folder.
    func testPosting() async throws {
        let defaults = try makeDefaults(), projects = await makeProjects(defaults)
        let recorder = RecorderModel(micDevices: MadeUpMicrophones(), micPreference: MicrophonePreference(defaults: defaults))
        recorder.pretend(.stopped)
        let project = try XCTUnwrap(projects.make("Connect your files to Claude"))
        await projects.settle()
        let recording = try await makeTake(in: project)
        try Take.file.write(forVideo: recording.screen)
        let claude = StandInClaude([Take.texts, Take.short])
        let model = DirectingModel(claude: claude, defaults: defaults, project: project), posting = model.posting
        func shoot(_ name: String, _ page: PostPage = .picture, size: CGSize = MadeUp.window) async throws {
            let studio = Studio(projects: projects, recorder: recorder, directing: model, room: .direct)
            try await self.shoot("post-\(name)", ContentView(studio: studio, page: page), size: size)
        }
        func finish() async throws {
            for _ in 0..<6000 where model.work != nil || model.exportProgress != nil { try await Task.sleep(for: .milliseconds(50)) }
            await posting.settle()
            for _ in 0..<500 where posting.isDrawing { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertNil(model.problem)
            XCTAssertNil(posting.problem)
        }
        model.open(recording)
        try await wait(for: model)
        posting.open()
        try await shoot("01-before")
        posting.setArticle(.substack, true)
        posting.setArticle(.x, true)
        try await shoot("02-before-with-articles", size: MadeUp.smallWindow)
        claude.isThinking = true
        posting.getReady()
        try await shoot("03-claude-is-writing")
        try await shoot("03-claude-is-writing-youtube", .place(.youTube))
        claude.isThinking = false
        try await finish()
        print("in the folder: \(try fm.subpathsOfDirectory(atPath: XCTUnwrap(posting.inside.folder).path).sorted().joined(separator: ", "))")

        let long = CGSize(width: 1320, height: 2100)
        try await shoot("04-thumbnail")
        try await shoot("04-thumbnail-all", size: CGSize(width: 1320, height: 1500))
        try await shoot("04-thumbnail-small", size: MadeUp.smallWindow)
        try await shoot("05-youtube", .place(.youTube))
        try await shoot("05-youtube-all", .place(.youTube), size: long)
        try await shoot("06-substack", .place(.substack))
        try await shoot("06-substack-all", .place(.substack), size: long)
        try await shoot("07-x-all", .place(.x), size: CGSize(width: 1320, height: 2900))
        posting.clipboard = NSPasteboard.withUniqueName()
        posting.copy(.youTubeTitle)
        posting.setLink(.youTube, of: 1, to: "https://youtu.be/abcdefghijk")
        posting.setLink(.substack, of: 1, to: "https://maya.substack.com/p/claude-reads-your-files")
        posting.fill("[how long it took you]", with: "one minute")
        posting.setPicture { $0.design = .window }
        try await finish()
        try await shoot("08-with-links", .place(.x))
        try await shoot("08-copied", .place(.youTube), size: MadeUp.smallWindow)
        try await shoot("09-other-look")
        // Everything that was made, to look at by itself.
        let kept = out.appendingPathComponent("Ready to post", isDirectory: true)
        try? fm.removeItem(at: kept)
        try fm.copyItem(at: project.folder(.posts), to: kept)

        // A short, and the moment that you see when a video is made.
        posting.leave()
        model.show(video: 2)
        try await wait(for: model)
        posting.setArticle(.substack, false)
        posting.setArticle(.x, false)
        posting.open()
        posting.getReady()
        try await finish()
        try await shoot("10-short")
        posting.leave()
        try await shoot("11-made")
        await projects.refresh()
        projects.show(project)
        let studio = Studio(projects: projects, recorder: recorder, directing: model)
        try await self.shoot("post-12-project", ContentView(studio: studio), size: CGSize(width: 1320, height: 1080))
        model.close()
    }

    /// Settings, where you connect your own Claude and check it, and what you see of that in the other rooms.
    func testClaude() async throws {
        let defaults = try makeDefaults(isChecked: false), projects = await makeProjects(defaults), mac = MadeUpMac(), box = folder.appendingPathComponent("box", isDirectory: true)
        let recorder = RecorderModel(micDevices: MadeUpMicrophones(), micPreference: MicrophonePreference(defaults: defaults))
        recorder.pretend(.stopped)
        let project = try XCTUnwrap(projects.make("Connect your files to Claude"))
        await projects.settle()
        let recording = try await makeTake(in: project)
        try Take.file.write(forVideo: recording.screen)
        let claude = ClaudeLink(code: SlowClaude(isReady: false), mailbox: Mailbox(folder: box), mac: mac.mac, defaults: defaults, extensionFile: folder.appendingPathComponent("a.mcpb"))
        let model = DirectingModel(claude: claude, defaults: defaults, project: project)
        func shoot(_ name: String, in room: Studio.Room = .settings, hearing: Transcriber.Readiness = .ready, size: CGSize = MadeUp.window, video: CGImage? = nil) async throws {
            let studio = Studio(projects: projects, recorder: recorder, directing: model, room: room)
            try await self.shoot("claude-\(name)", ContentView(studio: studio, hearing: { hearing }), size: size, video: video)
        }
        /// What the extension does: it says hello, Claude reads the question, and Claude hands in an answer.
        func hello(_ reading: String = "", generation: Int = Mailbox.generation) throws {
            try fm.createDirectory(at: box, withIntermediateDirectories: true)
            try Data(#"{"generation":\#(generation),"reading":"\#(reading)"}"#.utf8).write(to: box.appendingPathComponent("claude.json"))
            claude.look()
        }
        func ticket() throws -> String {
            try XCTUnwrap((JSONSerialization.jsonObject(with: Data(contentsOf: box.appendingPathComponent("question.json"))) as? [String: String])?["ticket"])
        }
        func waitForQuestion() async throws { for _ in 0..<100 where claude.turn == nil { try await Task.sleep(for: .milliseconds(20)) } }

        // Someone new, on a Mac that is new too.
        try await shoot("1-no-claude-app", hearing: .notYet(.notAsked), size: CGSize(width: 1320, height: 1080))
        mac.hasClaudeApp = true
        try await shoot("2-connect")
        try await shoot("2-connect-projects", in: .projects)
        try await shoot("2-connect-direct", in: .direct, size: MadeUp.smallWindow)
        claude.addExtension()
        try await shoot("3-install", size: MadeUp.smallWindow)
        claude.finishAdding()
        try await shoot("4-not-checked")
        try await shoot("4-not-checked-projects", in: .projects)

        // The check, through the Claude app. First you see what is coming.
        var checking = Task { await claude.check() }
        try await waitForQuestion()
        try await shoot("5-before-claude-opens")
        claude.openClaude()
        try await shoot("5-check-your-turn")
        try hello(ticket())
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(claude.turn?.isYours, false)
        XCTAssertEqual(claude.turn?.isCheck, true)
        try await shoot("6-check-working")
        try Data(#"{"ticket":"\#(ticket())","answer":{"shots":[],"said":"This reached me. I'm ready to make your next cut whenever you are."}}"#.utf8).write(to: box.appendingPathComponent("answer.json"))
        await checking.value
        XCTAssertFalse(claude.needsYou)
        try await shoot("7-connected")
        // All of it, down to who makes the app.
        try await shoot("7-to-the-end", size: CGSize(width: 1320, height: 1360))
        // A Mac that still needs something for your voice.
        try await shoot("7-voice-not-checked", hearing: .notYet(.notAsked), size: CGSize(width: 1320, height: 1080))
        try await shoot("7-voice-no-dictation", hearing: .notYet(.noDictation), size: CGSize(width: 1320, height: 1080))
        try await shoot("7-voice-no-answer", hearing: .notYet(.noAnswer), size: CGSize(width: 1320, height: 1080))

        // In the Directing room.
        model.open(recording)
        try await wait(for: model)
        model.seek(to: try XCTUnwrap(model.timeline?.shots.first { $0.line.id == "p10" }).start + 2.2)
        let frame = try await playerPicture(model)
        try await shoot("8-desk", in: .direct, size: CGSize(width: 1320, height: 1180), video: frame)
        func ask() async throws {
            model.addNote("The opening is still a bit slow")
            model.makeNextCut()
            try await waitForQuestion()
        }
        try await ask()
        try await shoot("9-your-turn", in: .direct, video: frame)
        try await shoot("9-your-turn-settings")
        try hello(ticket())
        try await Task.sleep(for: .seconds(1))
        try await shoot("10-working", in: .direct, video: frame)
        model.stopAsking()
        claude.pick(.paste)
        try await ask()
        try await shoot("11-by-hand", in: .direct, video: frame)
        claude.copyQuestion()
        claude.paste("Hello")
        try await shoot("12-wrong-paste", in: .direct, size: MadeUp.smallWindow, video: frame)
        model.stopAsking()
        claude.startOver()
        try await shoot("13-from-scratch-desk", in: .direct, video: frame)

        // A cut by somebody who never pressed Check it now. They see what is coming too.
        claude.pick(.app)
        try hello()
        XCTAssertTrue(claude.isReady && claude.isFirstTime)
        try await ask()
        try await shoot("13-before-claude-opens-desk", in: .direct, video: frame)
        model.stopAsking()

        // A newer version of the app, while Claude still has the add-on from before.
        defaults.removeObject(forKey: "claude.added")
        try hello(generation: Mailbox.generation - 1)
        XCTAssertTrue(claude.needsNewExtension)
        try await shoot("16-new-add-on")
        try await shoot("16-new-add-on-projects", in: .projects)
        try await shoot("16-new-add-on-desk", in: .direct, video: frame)
        try hello()

        // The check by hand, and one through Claude Code that doesn't work.
        claude.pick(.paste)
        checking = Task { await claude.check() }
        try await waitForQuestion()
        try await shoot("14-check-by-hand")
        claude.stop()
        await checking.value
        model.close()
        let broken = ClaudeLink(code: BrokenClaude(), mailbox: Mailbox(folder: box), mac: mac.mac, defaults: defaults, extensionFile: nil)
        broken.pick(.code)
        await broken.check()
        let studio = Studio(projects: projects, recorder: recorder, directing: DirectingModel(claude: broken, defaults: defaults, project: project), room: .settings)
        try await self.shoot("claude-15-no-answer", ContentView(studio: studio), size: MadeUp.window)
    }

    /// The recording in the pictures: somebody who shows how to connect your files to Claude.
    private func makeTake(in project: Project) async throws -> DirectableRecording {
        let pictures = MadeUpRecording.Pictures(screen: try picture(FakeScreen(), size: MadeUp.screen, scale: 2), face: try picture(photo("presenter"), size: MadeUp.face))
        let place = try project.newRecording(at: moment("2026-12-29 at 15.04.05"))
        let recording = try await MadeUpRecording.make(in: place.deletingLastPathComponent(), name: place.lastPathComponent, seconds: Take.seconds, screenSeconds: Take.seconds - 1, pictures: pictures)
        try writeMouse(for: recording.screen)
        return recording
    }

    private func wait(for model: DirectingModel) async throws {
        try await Task.sleep(for: .milliseconds(100))
        for _ in 0..<500 where model.timeline == nil || model.player.currentItem == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(model.problem)
    }

    /// Pictures from a finished video, one for every two seconds.
    private func moments(of video: URL, _ name: String) async throws {
        let asset = AVURLAsset(url: video), generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let length = try await asset.load(.duration).seconds
        let (columns, width) = name == "wide" ? (5, 480.0) : (10, 240.0)
        var page = CIImage.empty()
        for (i, t) in stride(from: 0.4, to: length, by: 1.6).enumerated() {
            let frame = CIImage(cgImage: try await generator.image(at: CMTime(seconds: t, preferredTimescale: 600)).image), scale = width / frame.extent.width
            page = frame.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
                .transformed(by: CGAffineTransform(translationX: Double(i % columns) * (width + 8), y: -Double(i / columns) * (frame.extent.height * scale + 8))).composited(over: page)
        }
        try save(page.composited(over: CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.33)).cropped(to: page.extent)), as: "video-\(name)")
    }

    /// The pointer goes to the button and clicks it, like in `Take.lines`.
    private func writeMouse(for screen: URL) throws {
        let stops: [(Double, CGFloat, CGFloat)] = [(0, 700, 600), (15.2, 700, 600), (15.6, 1244, 338), (20.4, 1244, 338), (20.9, 1244, 490), (24.2, 1244, 490), (24.8, 560, 566), (27.6, 560, 640)]
        let clicks: [(Double, CGFloat, CGFloat)] = [(15.9, 1244, 338), (21.2, 1244, 490), (25, 560, 566)]
        let log = CursorLog(recordedAt: Date(), source: "appKitMonitor",
                            display: .init(id: 1, width: MadeUp.screen.width, height: MadeUp.screen.height, scale: 2), video: .init(width: 3024, height: 1964),
                            samples: stops.map { .init(t: $0.0, x: $0.1, y: $0.2) },
                            clicks: clicks.map { .init(t: $0.0, x: $0.1, y: $0.2, button: .left, phase: .down, buttonNumber: 0) })
        try log.write(to: CursorLog.url(forVideo: screen))
    }

    // MARK: Making the pictures

    /// A picture of a whole window, or of a dialog when it gets no size. A view's picture never holds
    /// video, so `video` is laid where the live preview or the player is.
    private func shoot(_ name: String, _ view: some View, size: CGSize? = nil, video: CGImage? = nil) async throws {
        _ = NSApplication.shared
        let isDialog = size == nil
        let content = view.overlay(alignment: .topLeading) { if !isDialog { WindowButtons() } }.frame(width: size?.width, height: size?.height)
        let host = NSHostingView(rootView: content.environment(\.controlActiveState, .key))
        let window = StillWindow(contentRect: CGRect(origin: .zero, size: size ?? host.fittingSize), styleMask: isDialog ? .borderless : [.titled, .fullSizeContentView],
                                 backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // The pictures in the lists load by themselves.
        try await Task.sleep(for: .seconds(1.5))
        if let video, let screen = surface(in: host) { cover(screen, with: video) }
        if let bubble = find(in: host, where: { $0 is WebcamBubbleHostView }) {
            let face = try photo("presenter").scaleEffect(x: -0.4, y: 0.4).frame(width: 400, height: 400)
            cover(bubble, with: try image(face.clipShape(Circle()).overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 5)), size: CGSize(width: 400, height: 400)))
        }
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("app-\(name).png"))
        window.contentView = nil
        window.close()
    }

    private func save(_ image: CIImage, as name: String) throws {
        try CIContext().writeJPEGRepresentation(of: image, to: out.appendingPathComponent("\(name).jpg"), colorSpace: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.88])
    }

    private func cover(_ view: NSView, with image: CGImage) {
        let picture = NSImageView(frame: view.bounds)
        picture.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        picture.imageScaling = .scaleProportionallyUpOrDown
        view.addSubview(picture)
    }

    /// The view that shows live video.
    private func surface(in view: NSView) -> NSView? {
        find(in: view) { ($0.layer?.sublayers ?? []).contains { $0 is AVPlayerLayer || $0 is AVSampleBufferDisplayLayer } }
    }

    private func find(in view: NSView, where matches: (NSView) -> Bool) -> NSView? {
        if matches(view) { return view }
        for child in view.subviews {
            if let found = find(in: child, where: matches) { return found }
        }
        return nil
    }

    /// What the player shows right now, drawn by the same code.
    private func playerPicture(_ model: DirectingModel) async throws -> CGImage {
        let item = try XCTUnwrap(model.player.currentItem)
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.videoComposition = item.videoComposition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: model.time, preferredTimescale: 600)).image
    }

    /// One of the photos in design/pictures/people, as big as what the camera sends. The lamp is on one
    /// side only, so a picture shows whether the face is mirrored.
    private func photo(_ name: String) throws -> some View {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let image = try XCTUnwrap(NSImage(contentsOf: root.appendingPathComponent("design/pictures/people/\(name).jpg")))
        return Image(nsImage: image).resizable().scaledToFill().frame(width: MadeUp.face.width, height: MadeUp.face.height).clipped()
    }

    private func image(_ view: some View, size: CGSize, scale: CGFloat = 1) throws -> CGImage {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = scale
        return try XCTUnwrap(renderer.cgImage)
    }

    private func picture(_ view: some View, size: CGSize, scale: CGFloat = 1) throws -> CVPixelBuffer {
        let image = try image(view, size: size, scale: scale)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, image.width, image.height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = try XCTUnwrap(made)
        CIContext().render(CIImage(cgImage: image), to: buffer)
        return buffer
    }
}

/// Looks like the window you are working in, without taking the focus away from anything.
private final class StillWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

// MARK: - What is in them

private enum MadeUp {
    static let screen = CGSize(width: 1512, height: 982)
    static let face = CGSize(width: 1920, height: 1080)
    static let window = CGSize(width: 1320, height: 880), smallWindow = CGSize(width: 1080, height: 700)
    static let name = "Maya", role = "Project manager"
    /// The middle of the second Connect button (0 to 1 across the screen).
    static let button = CGPoint(x: 1244.0 / 1512, y: 338.0 / 982)
}

/// So the real microphones on this Mac are never in a picture.
private struct MadeUpMicrophones: AudioInputDeviceListing {
    func audioInputDevices() -> [AudioInputDevice] { [AudioInputDevice(id: "a", name: "Wireless microphone"), AudioInputDevice(id: "b", name: "Built-in microphone")] }
}

/// A take of forty seconds, and what was made from it.
private enum Take {
    static let seconds = 40.0

    private static func line(_ id: String, _ start: Double, _ end: Double, _ text: String, click: TakeClick? = nil, rest: TakeClick? = nil) -> TakeLine {
        TakeLine(id: id, start: start, end: end, words: WordMaker.words(in: text, start: start + 0.1, end: end - 0.2), clicks: [click].compactMap { $0 }, rests: [rest].compactMap { $0 })
    }

    private static func at(_ t: Double, _ x: Double, _ y: Double) -> TakeClick { TakeClick(t: t, x: x / MadeUp.screen.width, y: y / MadeUp.screen.height) }

    static let lines = [
        line("p1", 0.1, 3.2, "Right, so in this one I want to show you something."),
        line("p2", 3.2, 6.8, "Claude can read your files, so you never copy and paste again."),
        line("p3", 6.8, 10.4, "I set this up once, and it saves me three hours every week."),
        line("p4", 10.4, 13.6, "It takes about a minute, so let me show you."),
        line("p5", 13.6, 17, "Open connectors, find your drive, and press connect.", click: at(15.9, 1244, 338)),
        line("p6", 17, 19.4, "Um, wait, let me do that again."),
        line("p7", 19.4, 23, "It asks you to sign in, and you choose what Claude may see.", click: at(21.2, 1244, 490)),
        line("p8", 23, 26.4, "Then ask a question the way you would ask a colleague.", click: at(25, 560, 566)),
        line("p9", 26.4, 30, "And look, it found the right file by itself.", rest: at(27.6, 560, 640)),
        line("p10", 30, 33.6, "You can do the same with your calendar and your mail."),
        line("p11", 33.6, 37.2, "So connect one app today, and see what you stop doing by hand."),
        line("p12", 37.2, 39.6, "That's it. See you in the next one."),
    ]

    private static let ideas = [
        Broll(line: "p3", kind: .graphic, idea: "The hours you get back, counting up.", art: .number, title: "Saved every week", items: ["3 hours"], use: true),
        Broll(line: "p8", kind: .graphic, idea: "The question gets typed, so people can copy it.", art: .typing, title: "Ask it like this", items: ["Which report did we send in March?"]),
        Broll(line: "p11", kind: .film, idea: "Your hands closing the laptop and picking up a coffee."),
    ]

    private static func wide(_ id: Int, said: String, ask: String = "", more: [Shot] = []) -> Cut {
        Cut(id: id, shots: [
            Shot(line: "p2", layout: .face, title: "Stop copying and pasting", chapter: "Why bother"), Shot(line: "p3", layout: .face), Shot(line: "p4", layout: .face),
            Shot(line: "p5", layout: .screen, zoom: true, chapter: "Connect your files"), Shot(line: "p7", layout: .screen), Shot(line: "p8", layout: .screen, zoom: true, title: "Ask like a person"),
            Shot(line: "p9", layout: .split), Shot(line: "p10", layout: .split, chapter: "What else it can do"),
        ] + more + [Shot(line: "p11", layout: .face), Shot(line: "p12", layout: .face)], broll: ideas, said: said, ask: ask, fixes: [WordFix(line: "p2", heard: "Clog", meant: "Claude")])
    }

    static let file = DirectingFile(lines: lines, videos: [
        Video(id: 1, format: .wide, name: "Connect your files", cuts: [
            LocalCut.everything(lines: lines, hasFace: true, format: .wide),
            wide(2, said: "I opened on the reason to stay and took out the warm-up."),
            wide(3, said: "I took out the bit where you start again, and the demo now begins ten seconds in. I kept your face for the ending because it lands better.",
                 ask: "If you have ten seconds, record your reaction when the answer comes back.", more: [Shot(line: "c1", layout: .face)]),
        ], current: 2, music: Music(track: "app:orbit")),
        Video(id: 2, format: .tall, name: "Never copy and paste", cuts: [
            Cut(id: 1, shots: [Shot(line: "p2", layout: .face, title: "Stop copying and pasting"), Shot(line: "p3", layout: .face), Shot(line: "p5", layout: .split, zoom: true),
                               Shot(line: "p8", layout: .split, zoom: true), Shot(line: "p9", layout: .screen), Shot(line: "p11", layout: .face)], broll: ideas,
                said: "It says what you get in the first three seconds, and it ends on something people can do today."),
        ]),
        Video(id: 3, format: .tall, name: "Three hours a week", cuts: [Cut(id: 1, shots: [Shot(line: "p3", layout: .face, title: "Three hours back"), Shot(line: "p4", layout: .face)], said: "A quick one.")]),
    ], clips: [Clip(id: "c1", file: "My desk.mov", about: "My desk, with the laptop open", seconds: 3.9)], look: Look(name: MadeUp.name, role: MadeUp.role))
}

/// What Claude writes to go with that take, in these pictures.
private extension Take {
    static let texts = #"""
        {"structured_output":{"shots":[],"broll":[],"fixes":[],"said":"I led with the three hours a week, because that is the strongest thing you say. Check the steps in the article before you post it.",
        "rule":"","ask":"How long did it take you the first time?","post":{
        "topic":"Connect Claude to your files",
        "titles":["Claude reads your files: a one-minute set-up","Connect your drive to Claude, step by step"],
        "pictureWords":["3 hours back","Ask your files","One minute, once","No more copying"],
        "youTubeTitle":"How to connect Claude to your files",
        "youTubeDescription":"Claude can read your own files, so you can ask about a report without copying it into a chat first. You set it up once, and it takes about a minute.\n\nIn this video I open the connectors, connect my drive, and choose what Claude may see. Then I ask a question the way I would ask a colleague, and it finds the right file by itself.\n\nThe same steps work for your calendar and your mail. Start with one app, and see what you stop doing by hand.",
        "youTubeTags":"Claude, Claude connectors, connect files to Claude, AI for project managers, Google Drive, work with your files, save time at work",
        "substackTitle":"How to connect Claude to your files",
        "substackSubtitle":"Set it up in a minute, and ask about your reports without copying them into a chat.",
        "substackArticle":"Most of the time I lose to AI goes into feeding it. I look for a report, copy it, paste it and explain what it is, and then I do the same again the next day.\n\nClaude can read those files itself. This is how I set that up, and at the end you can ask about any document in your drive.\n\n[YouTube link]\n\n## Step 1: open the connectors\n\nA connector gives Claude access to **one app** that you already use. You find them in the settings:\n\n1. Open **Connectors**.\n2. Find your drive, and press **Connect**.\n3. Sign in, and choose what Claude may see.\n\n## Step 2: ask it like a colleague\n\nYou don't have to say where the file is. Ask for what you need:\n\n```\nWhich report did we send in March?\nGive me the three decisions in it, and who they are for.\n```\n\n## Check what you get\n\n- Open the file that it found, and see whether it is the newest one.\n- Compare every number with the source.\n\nIt took me [how long it took you] the first time. The same steps work for your calendar and your mail.\n\nWhat would you ask your files first?",
        "xPost":"I stopped copying reports into Claude. It reads them in my drive now, and that saves me three hours every week. Here is the whole set-up, in one minute.",
        "promo1":"Looking for a file, copying it and explaining it takes longer than the question.\n\nConnect your drive once, and you only ask the question.\n\n[YouTube link]",
        "promo2":"Choose what Claude may see before you connect anything.\n\nOne folder is enough to start with, and you can add more later.\n\n[Substack link]",
        "promo3":"If Claude could read one folder of yours today, which one would save you the most work?\n\n[X article link]",
        "xArticleTitle":"How I let Claude read my files",
        "xArticle":"I run a lot of projects, and every one of them has its own reports. I used to copy them into a chat, one by one.\n\n## The problem\n\nCopying is slow, and it goes wrong. I pasted an older version more than once.\n\n## What I do now\n\nI connected my drive to Claude. I chose what it may see, and I ask my question the way I would ask a colleague.\n\n- It finds the file by itself.\n- It tells me where the answer comes from.\n\n## Where it falls short\n\nIt can still pick an older file, so I open what it found.\n\nThe prompts that I use are complete on Substack.\n\n[Substack link]"}}}
        """#
    static let short = #"""
        {"structured_output":{"shots":[],"broll":[],"fixes":[],"said":"A short text for a short video.","rule":"","ask":"","post":{"topic":"Never copy and paste","titles":["Claude finds the file for you"],
        "pictureWords":["Stop copying","3 hours back"],"youTubeTitle":"Ask Claude about your files","youTubeDescription":"Connect your drive to Claude once, and ask about any file in it.","youTubeTags":"Claude, files",
        "substackTitle":"Ask your files a question","substackSubtitle":"Connect your drive once.","substackPost":"I used to copy reports into Claude. Now it reads them itself.\n\n[YouTube link]\n\nWhich file would you ask about first?",
        "xPost":"Claude reads my files now, so I only ask the question.","promo1":"One minute to set up.\n\n[YouTube link]","promo2":"Start with one folder.\n\n[Substack link]","promo3":"Which folder would you start with?\n\n[YouTube link]"}}}
        """#
}

/// A made-up Mac screen with the text sizes real apps have.
private struct FakeScreen: View {
    private let apps: [(name: String, about: String, color: Color)] = [
        ("Mail", "Search and read your email", .red), ("Drive", "Find and open your files", .green), ("Calendar", "See your day and book time", .blue),
        ("Notes", "Read and write pages", .black), ("Chat", "Catch up on channels", .purple), ("Designs", "Look at designs", .orange),
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.42, green: 0.53, blue: 0.77), Color(red: 0.79, green: 0.64, blue: 0.72)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Color.white.opacity(0.55).frame(height: 28)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(["New chat", "Projects", "Files", "Settings"], id: \.self) { Text($0) }
                    Spacer()
                }
                .padding(24).padding(.top, 30).frame(width: 240, alignment: .leading).background(Color(red: 0.94, green: 0.93, blue: 0.9))
                Color(red: 0.99, green: 0.99, blue: 0.98)
            }
            .frame(width: 1180, height: 800).clipShape(RoundedRectangle(cornerRadius: 12)).offset(x: 166, y: 90)
            Text("Connectors").font(.system(size: 26, weight: .bold)).offset(x: 446, y: 134)
            Text("Let Claude use the apps you already work in.").foregroundStyle(.gray).offset(x: 446, y: 174)
            ForEach(Array(apps.enumerated()), id: \.offset) { i, app in
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 8).fill(app.color).frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.system(size: 14, weight: .semibold))
                        Text(app.about).font(.system(size: 12)).foregroundStyle(.gray)
                    }
                    Spacer()
                    Text("Connect").fontWeight(.semibold).foregroundStyle(.white).frame(width: 84, height: 32)
                        .background(.black, in: RoundedRectangle(cornerRadius: 8))
                }
                .padding(.leading, 16).padding(.trailing, 20)
                .frame(width: 860, height: 64)
                .background(.white, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(white: 0.87)))
                .offset(x: 446, y: 230 + CGFloat(i) * 76)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(.black)
    }
}

/// Two more Mac screens, which are only seen small: a week in a calendar, and a plan with bars.
private struct FakeBoard: View {
    var title: String
    var sky: [Color]
    var blocks: [(place: CGRect, color: Color)]

    static let week: FakeBoard = {
        let meetings: [(day: Double, from: Double, hours: Double, color: Color)] = [
            (0, 0, 2, .blue), (0, 3, 1, .orange), (1, 1, 3, .green), (2, 0, 1, .orange), (2, 2, 2, .blue), (3, 1, 1, .purple), (3, 3, 2, .green), (4, 0, 3, .blue),
        ]
        return FakeBoard(title: "This week", sky: [Color(red: 0.16, green: 0.42, blue: 0.45), Color(red: 0.6, green: 0.76, blue: 0.64)], blocks: meetings.map {
            (CGRect(x: 150 + $0.day * 246, y: 214 + $0.from * 130, width: 228, height: $0.hours * 130 - 14), $0.color)
        })
    }()

    static let plan: FakeBoard = {
        let tasks: [(from: Double, weeks: Double, color: Color)] = [(0, 3, .blue), (2, 3, .purple), (3, 4, .green), (5, 2, .orange), (6, 2, .red)]
        var board = FakeBoard(title: "Project plan", sky: [Color(red: 0.36, green: 0.25, blue: 0.45), Color(red: 0.86, green: 0.56, blue: 0.45)], blocks: [])
        for (i, task) in tasks.enumerated() {
            let y = 214 + Double(i) * 122
            board.blocks.append((CGRect(x: 150, y: y + 14, width: 210, height: 26), .gray))
            board.blocks.append((CGRect(x: 440 + task.from * 114, y: y, width: task.weeks * 114, height: 54), task.color))
        }
        return board
    }()

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: sky, startPoint: .topLeading, endPoint: .bottomTrailing)
            Color(red: 0.99, green: 0.99, blue: 0.98).frame(width: 1320, height: 820).clipShape(RoundedRectangle(cornerRadius: 12)).offset(x: 96, y: 82)
            Text(title).font(.system(size: 46, weight: .bold)).foregroundStyle(.black).offset(x: 150, y: 118)
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                RoundedRectangle(cornerRadius: 10).fill(block.color.opacity(0.7)).frame(width: block.place.width, height: block.place.height)
                    .offset(x: block.place.minX, y: block.place.minY)
            }
        }
    }
}

/// The three buttons of a window, which are not part of what the app draws itself.
private struct WindowButtons: View {
    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(Color(red: 1, green: 0.37, blue: 0.34))
            Circle().fill(Color(red: 1, green: 0.74, blue: 0.18))
            Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25))
        }
        .frame(width: 58, height: 14)
        .padding(.leading, 14).padding(.top, 9)
        .ignoresSafeArea()
    }
}
