import AVFoundation
import XCTest
@testable import CaptureOnly

/// The Directing room from start to finish with a stand-in for Claude: opening a recording, giving
/// notes, getting the next cut, and lining the pieces up in time. All recordings are made up.
final class DirectingRoomTests: XCTestCase {
    private var folder: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws { folder = try RedTeam.makeTempFolder("directing-room") }
    override func tearDownWithError() throws { try? fm.removeItem(at: folder) }

    /// Gives fixed answers, one after the other, and remembers what it was asked.
    private final class StandInClaude: CutWriting, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [String]
        private var asked: [String] = []

        init(_ answers: [String]) { self.answers = answers }

        var isReady: Bool { true }
        var questions: [String] { lock.withLock { asked } }

        func reply(to prompt: String) async throws -> CutReply {
            let answer = lock.withLock {
                asked.append(prompt)
                return answers.isEmpty ? "" : answers.removeFirst()
            }
            return try ClaudeConnector.decode(Data(answer.utf8))
        }
    }

    private let lines = [
        TakeLine(id: "p1", start: 0.1, end: 1.1, words: [SpokenWord(text: "Hello", start: 0.2, end: 0.6)], clicks: []),
        TakeLine(id: "p2", start: 1.1, end: 2.5, words: [SpokenWord(text: "Click here", start: 1.3, end: 2)], clicks: [TakeClick(t: 1.8, x: 0.7, y: 0.4)]),
        TakeLine(id: "p3", start: 2.5, end: 3.7, words: [SpokenWord(text: "Bye", start: 2.8, end: 3.2)], clicks: []),
    ]

    @MainActor
    private func wait(for what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), "waited too long for \(what)")
    }

    /// Opens a made-up recording whose words are already known, so no speech engine is needed.
    @MainActor
    private func openRoom(_ claude: StandInClaude, defaults: UserDefaults, format: VideoFormat = .tall) async throws -> DirectingModel {
        let recording = try await MadeUpRecording.make(in: folder)
        let first = LocalCut.everything(lines: lines, hasFace: true, format: format)
        try DirectingFile(lines: lines, videos: [Video(id: 1, format: format, name: format.name, cuts: [first])])
            .write(forVideo: recording.screen)
        let model = DirectingModel(claude: claude, defaults: defaults, project: .earlier(in: folder))
        model.refresh()
        XCTAssertEqual(model.recordings.count, 1)
        XCTAssertEqual(model.recordings.first?.hasCuts, true)
        model.open(try XCTUnwrap(model.recordings.first))
        try await wait(for: "the first cut") { model.timeline != nil }
        XCTAssertEqual(model.stage, .ready)
        XCTAssertNil(model.problem)
        return model
    }

    private func privateDefaults() throws -> (UserDefaults, String) {
        let name = "directing-room-tests-\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }

    @MainActor
    func testFromANoteToTheNextCut() async throws {
        let (defaults, suite) = try privateDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let claude = StandInClaude([
            #"{"structured_output":{"shots":[{"line":"p2","layout":"split","zoom":true},{"line":"p1","layout":"face"}],"broll":[],"fixes":[{"line":"p1","heard":"Hello","meant":"Hallo"}],"said":"Shorter now.","rule":"Get to the point fast","ask":""}}"#,
            #"{"structured_output":{"shots":[],"broll":[{"line":"p1","kind":"graphic","idea":"A big hello","title":"Hello","use":true}],"said":"","rule":"","ask":""}}"#,
        ])
        let model = try await openRoom(claude, defaults: defaults)
        XCTAssertEqual(claude.questions, [], "opening a recording sends nothing")
        XCTAssertEqual(model.duration, 3.6, accuracy: 0.05)

        model.addNote("Shorter please")
        XCTAssertTrue(model.hasNotes)
        model.makeNextCut()
        XCTAssertEqual(model.work, .cutting)
        try await wait(for: "the next cut") { model.work == nil && model.timeline?.shots.count == 2 }
        XCTAssertNil(model.problem)
        XCTAssertTrue(claude.questions.first?.contains("Shorter please") == true)
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p2", "p1"])
        XCTAssertEqual(model.cut?.said, "Shorter now.")
        XCTAssertEqual(model.leftOut.map(\.id), ["p3"])
        XCTAssertEqual(model.notes, [], "the notes are used up")
        XCTAssertEqual(model.rules, ["Get to the point fast"])
        XCTAssertEqual(model.lines.first?.text, "Hallo", "a misheard word is put right")
        XCTAssertEqual(model.timeline?.shots.last?.line.text, "Hallo", "also in the captions")
        XCTAssertEqual(model.cut?.fixesInWords, "“Hello” is now “Hallo”")
        let screen = try XCTUnwrap(model.recording?.screen)
        XCTAssertEqual(DirectingFile.load(forVideo: screen), model.file, "every cut is saved")

        // B-roll is only in the video once you say so.
        model.pitchBroll()
        try await wait(for: "the ideas") { model.work == nil }
        let idea = try XCTUnwrap(model.cut?.usableBroll.first)
        XCTAssertFalse(idea.use)
        XCTAssertEqual(model.cuts.count, 2, "ideas don't make a new cut")
        model.watch(idea)
        try await wait(for: "the idea to play") { model.isPlaying }
        XCTAssertNotNil(model.timeline?.shots.last?.broll)
        XCTAssertEqual(DirectingFile.load(forVideo: screen)?.videos.first?.cuts.last?.broll.first?.use, false, "watching is not approving")
        model.toggleUse(idea)
        XCTAssertEqual(model.cut?.usableBroll.first?.use, true)

        // Going back, and putting a line back.
        model.show(cut: 0)
        XCTAssertEqual(model.cut?.shots.count, 3)
        model.show(cut: 1)
        model.putBack(lines[2])
        XCTAssertEqual(model.cuts.count, 3, "Claude's cut stays as it was, yours is a new one")
        XCTAssertEqual(model.cuts.map(\.byHand), [false, false, true])
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p2", "p1", "p3"])
        XCTAssertEqual(model.leftOut, [])
        try await wait(for: "the longer cut") { model.timeline?.shots.count == 3 }

        // Your taste is remembered for the next recording, until you say forget it.
        XCTAssertEqual(DirectingModel(claude: claude, defaults: defaults, project: .earlier(in: folder)).rules, ["Get to the point fast"])
        model.forget("Get to the point fast")
        XCTAssertEqual(DirectingModel(claude: claude, defaults: defaults, project: .earlier(in: folder)).rules, [])
        model.close()
        XCTAssertEqual(model.stage, .library)
        XCTAssertEqual(claude.questions.count, 2, "Claude is only asked when you press a button")
    }

    @MainActor
    func testAProblemWithClaudeChangesNothing() async throws {
        let (defaults, suite) = try privateDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = try await openRoom(StandInClaude([#"{"is_error":true,"result":"You have hit your limit"}"#, "nonsense"]), defaults: defaults)
        let before = model.file
        for expected in ["You have hit your limit", "try again"] {
            model.addNote("Shorter")
            model.makeNextCut()
            try await wait(for: "the answer") { model.work == nil }
            XCTAssertTrue(model.problem?.contains(expected) == true, model.problem ?? "no problem shown")
            XCTAssertEqual(model.file, before)
            XCTAssertEqual(model.notes, ["Shorter"], "your note isn't lost")
        }
    }

    // MARK: Videos

    /// The first time, you say what you want to make while the app is still writing down your words.
    @MainActor
    func testYouSayWhatToMakeTheFirstTime() async throws {
        let (defaults, suite) = try privateDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let recording = try await MadeUpRecording.make(in: folder)
        // Something is wrong with what was saved before. It may hold cuts you want back.
        try Data("damaged".utf8).write(to: DirectingFile.url(forVideo: recording.screen))
        let model = DirectingModel(claude: StandInClaude([]), defaults: defaults, project: .earlier(in: folder)) { _, progress in
            progress(0.5)
            try await Task.sleep(for: .milliseconds(100))
            return [SpokenWord(text: "Hello", start: 0.3, end: 0.7), SpokenWord(text: "there.", start: 0.8, end: 1.2)]
        }
        model.open(recording)
        try await wait(for: "it to listen") { model.isNew }
        XCTAssertNil(model.wanted)
        try await wait(for: "all the words") { model.stage == .reading(1) }
        XCTAssertNil(model.file, "nothing is made before you say what")
        model.choose(.wide)
        XCTAssertEqual(model.stage, .ready)
        XCTAssertEqual(model.video?.format, .wide)
        XCTAssertEqual(model.lines.map(\.text), ["Hello there."])
        XCTAssertTrue(model.needsFirstCut)
        XCTAssertEqual(DirectingFile.load(forVideo: recording.screen), model.file)
        XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent("Recording T.directing.unreadable.json").path))

        model.open(recording)
        try await wait(for: "the saved cut") { model.stage == .ready }
        XCTAssertFalse(model.isNew, "from then on it opens right away")
        model.close()

        try Data(#"{"version":9}"#.utf8).write(to: DirectingFile.url(forVideo: recording.screen))
        model.open(recording)
        try await wait(for: "a clear answer") { if case .failed = model.stage { true } else { false } }
        XCTAssertEqual(try Data(contentsOf: DirectingFile.url(forVideo: recording.screen)), Data(#"{"version":9}"#.utf8), "a later version's file isn't touched")
        model.close()
    }

    /// On a new Mac you have to switch something on first. After that it goes on with what you picked.
    @MainActor
    func testTryingAgainKeepsWhatYouPicked() async throws {
        let (defaults, suite) = try privateDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let recording = try await MadeUpRecording.make(in: folder)
        let dictation = folder.appendingPathComponent("Dictation is on")
        let model = DirectingModel(claude: StandInClaude([]), defaults: defaults, project: .earlier(in: folder)) { _, _ in
            try await Task.sleep(for: .milliseconds(100))
            guard FileManager.default.fileExists(atPath: dictation.path) else { throw Transcriber.Problem.noDictation }
            return [SpokenWord(text: "Hello.", start: 0.3, end: 0.7)]
        }
        model.open(recording)
        try await wait(for: "it to listen") { model.isNew }
        model.choose(.tall)
        try await wait(for: "the reason") { if case .failed = model.stage { true } else { false } }
        XCTAssertEqual(model.stage, .failed(Transcriber.Problem.noDictation.localizedDescription, .noDictation))
        try Data().write(to: dictation)
        model.tryAgain()
        try await wait(for: "the first cut") { model.stage == .ready }
        XCTAssertEqual(model.video?.format, .tall, "you don't have to pick it again")
        model.tryAgain()
        XCTAssertEqual(model.stage, .ready, "only something that went wrong starts again")
        model.close()
    }

    @MainActor
    func testShortsFromAFullSizeVideo() async throws {
        let (defaults, suite) = try privateDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let claude = StandInClaude([
            #"{"structured_output":{"shots":[],"broll":[],"shorts":[{"name":"The click","why":"Quick win.","shots":[{"line":"p2","layout":"split","title":"Do this"}]}],"fixes":[{"line":"p1","heard":"Hello","meant":"Hallo"}],"said":"","rule":"","ask":""}}"#,
            #"{"structured_output":{"shots":[],"broll":[],"shorts":[],"fixes":[],"said":"","rule":"","ask":""}}"#,
        ])
        let model = try await openRoom(claude, defaults: defaults, format: .wide)
        XCTAssertEqual(model.cut?.shots.map(\.layout), [.face, .screen, .face])
        model.setMusic("app:drift")
        model.findShorts()
        XCTAssertEqual(model.work, .findingShorts)
        try await wait(for: "the shorts") { model.work == nil && model.timeline?.format == .tall }
        XCTAssertEqual(model.videos.map(\.name), ["Full size", "The click"])
        XCTAssertEqual(model.video?.id, 2, "the first one is on screen")
        XCTAssertEqual(model.video?.music?.track, "app:drift")
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p2"])
        XCTAssertEqual(model.lines[0].text, "Hallo", "a misheard word is put right in every video")
        XCTAssertEqual(model.cut?.fixesInWords, "“Hello” is now “Hallo”", "and you can read what was changed")
        XCTAssertFalse(model.canUndo, "undo only goes back over your own changes")

        // Nothing found: said in words, and nothing changes.
        model.show(video: 1)
        let before = model.file
        model.findShorts()
        try await wait(for: "the answer") { model.work == nil }
        XCTAssertNotNil(model.problem)
        XCTAssertEqual(model.file, before)

        model.addVideo(.tall)
        XCTAssertEqual(model.videos.map(\.name), ["Full size", "The click", "Short 2"])
        XCTAssertEqual(model.video?.id, 3)
        XCTAssertEqual(model.cut?.shots.count, 3, "it starts with everything you said")
        model.rename(video: 3, to: " Second\nshort ")
        XCTAssertEqual(model.video?.name, "Second short")
        model.remove(video: 2)
        XCTAssertEqual(model.videos.map(\.id), [1, 3])
        XCTAssertEqual(model.video?.id, 3, "the one you were working on stays on screen")
        model.undo()
        XCTAssertEqual(model.videos.map(\.id), [1, 2, 3])
        model.close()
    }

    // MARK: Your own changes

    @MainActor
    func testSmallChangesByHandAndBack() async throws {
        let (defaults, suite) = try privateDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = try await openRoom(StandInClaude([]), defaults: defaults, format: .wide)
        func settled(_ shots: Int) async throws {
            try await wait(for: "the changed cut") { model.timeline?.shots.count == shots && model.timeline?.duration == model.duration }
            try await Task.sleep(for: .milliseconds(60))
            model.pause()
        }
        model.seek(to: 1.5)
        XCTAssertEqual(model.moment?.line.id, "p2")
        model.setLayout(.split)
        XCTAssertEqual(model.cuts.count, 2, "the first cut stays as it was")
        XCTAssertEqual(model.cuts[0].shots[1].layout, .screen)
        XCTAssertEqual(model.cut?.shots[1], Shot(line: "p2", layout: .split, zoom: true, mine: true))
        XCTAssertEqual(model.cut?.byHand, true)
        XCTAssertTrue(model.needsFirstCut, "Claude hasn't made one yet")
        try await settled(3)
        model.setZoom(false)
        model.setTitle("Here\nit is", of: "p2")
        model.setChapter("The demo", of: "p2")
        XCTAssertEqual(model.cuts.count, 2, "more changes go into the same cut")
        XCTAssertEqual(model.cut?.shots[1].title, "Here it is")
        model.setLayout(.split)
        try await settled(3)

        // Start here, and a little back again.
        model.seek(to: 1.5)
        model.trimHere(.start)
        XCTAssertEqual(try XCTUnwrap(model.cut?.shots[1].head), 0.5, accuracy: 0.02)
        try await wait(for: "the new start to play") { model.isPlaying }
        try await settled(3)
        model.nudge(.start, by: -0.2)
        model.nudge(.end, by: 0.1)
        XCTAssertEqual(try XCTUnwrap(model.cut?.shots[1].head), 0.3, accuracy: 0.02)
        XCTAssertEqual(try XCTUnwrap(model.cut?.shots[1].tail), 0.1, accuracy: 0.001)
        for _ in 0..<40 { model.nudge(.end, by: 0.1) }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(model.moment.map { $0.line.trimmed(by: $0.shot).duration }), Shot.leastLeft - 0.001, "something always stays")
        try await settled(3)

        model.seek(to: 0.2)
        model.move(by: 1)
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p2", "p1", "p3"])
        try await settled(3)
        XCTAssertEqual(model.moment?.line.id, "p1", "the player goes along")
        model.cutOut()
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p2", "p3"])
        XCTAssertEqual(model.leftOut.map(\.id), ["p1"])
        try await settled(2)
        model.setWords(of: "p1", to: "Hello there")
        XCTAssertEqual(model.lines[0].text, "Hello there")

        model.undo()
        model.undo()
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p2", "p1", "p3"])
        XCTAssertEqual(model.lines[0].text, "Hello")
        model.redo()
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p2", "p3"])
        while model.canUndo { model.undo() }
        XCTAssertEqual(model.cuts.count, 1)
        XCTAssertEqual(model.cut, LocalCut.everything(lines: lines, hasFace: true, format: .wide), "all the way back")
        let screen = try XCTUnwrap(model.recording?.screen)
        XCTAssertEqual(DirectingFile.load(forVideo: screen), model.file)
        model.close()
        XCTAssertFalse(model.canRedo)
    }

    @MainActor
    func testYourOwnClipsAndMusic() async throws {
        let (defaults, suite) = try privateDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let claude = StandInClaude(["nonsense"])
        let model = try await openRoom(claude, defaults: defaults, format: .wide)
        let screen = try XCTUnwrap(model.recording?.screen)
        let elsewhere = try RedTeam.makeTempFolder("clip")
        defer { try? fm.removeItem(at: elsewhere) }
        let desk = elsewhere.appendingPathComponent("Secret 7731.mov")
        try fm.copyItem(at: screen, to: desk)

        model.add([desk, desk, elsewhere.appendingPathComponent("notes.txt")])
        XCTAssertEqual(model.adding, 3)
        try await wait(for: "the clip") { model.adding == 0 }
        XCTAssertEqual(model.clips.map(\.file), ["Secret 7731.mov"], "the same clip once")
        XCTAssertTrue(model.problem?.contains("notes.txt can't be used") == true, model.problem ?? "no problem shown")
        model.dismissProblem()
        let clip = try XCTUnwrap(model.clips.first)
        XCTAssertEqual(clip.seconds, 4, accuracy: 0.2)
        XCTAssertTrue(model.isThere(clip))

        // Over your voice, and by itself.
        model.cover("p2", with: clip)
        XCTAssertEqual(model.cut?.usableBroll.map(\.clip), ["c1"])
        try await wait(for: "the clip over your voice") { model.timeline?.shots.contains { $0.clip == "c1" } == true }
        model.seek(to: 0.2)
        model.playNext(clip)
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p1", "c1", "p2", "p3"])
        try await wait(for: "the longer cut") { model.timeline?.shots.count == 4 }
        XCTAssertNil(model.problem)
        model.addNote("Shorter")
        model.makeNextCut()
        try await wait(for: "the answer") { model.work == nil }
        XCTAssertEqual(claude.questions.count, 1)
        XCTAssertTrue(claude.questions[0].contains("c1 | 4."))
        XCTAssertFalse(claude.questions[0].contains("7731"), "the name of your file never goes out")
        model.describe(clip, as: "My desk")
        XCTAssertEqual(model.clips.first?.name, "My desk")

        model.uncover("p2")
        XCTAssertEqual(model.cut?.broll, [])
        model.remove(clip)
        XCTAssertEqual(model.clips, [])
        XCTAssertEqual(model.cut?.shots.map(\.line), ["p1", "p2", "p3"])
        XCTAssertNotNil(OwnFiles.find("Secret 7731.mov", .clip, in: .earlier(in: folder)), "the copy stays")
        XCTAssertTrue(fm.fileExists(atPath: desk.path), "and so does the original")

        // Sound and look. The next recording starts with the same look.
        model.setMusic("app:orbit")
        model.setMusic(loudness: 9)
        XCTAssertEqual(model.video?.music, Music(track: "app:orbit", loudness: 1))
        model.setMusic("../../song.mp3")
        XCTAssertNil(model.video?.music)
        model.setCaptions(false)
        XCTAssertEqual(model.video?.captions, false)
        model.setLook(Look(font: "Futura-Bold", size: 7, accent: .lime))
        XCTAssertEqual(model.look, Look(font: "Futura-Bold", size: 1.5, accent: .lime))
        XCTAssertEqual(DirectingFile.load(forVideo: screen), model.file)
        let extras = DirectingModel.extras(for: Video(id: 1, format: .wide, name: "", cuts: [], music: Music(track: "gone.mp3")), look: Look(sounds: true), clips: [clip], in: .earlier(in: folder))
        XCTAssertNil(extras.song, "music that is gone is left out")
        XCTAssertEqual(extras.clips.keys.sorted(), ["c1"])
        model.close()
    }

    // MARK: Lining up the pieces

    /// The moment of a file that a track shows at a moment of the cut. nil where it shows nothing.
    private func moment(_ track: AVMutableCompositionTrack, at t: Double) -> Double? {
        guard let segment = track.segments.first(where: {
            t >= $0.timeMapping.target.start.seconds && t < $0.timeMapping.target.end.seconds
        }), !segment.isEmpty else { return nil }
        let map = segment.timeMapping
        return map.source.start.seconds + (t - map.target.start.seconds) * map.source.duration.seconds / map.target.duration.seconds
    }

    /// Screen, face and voice always show the same moment of the take, at any speed, with a camera
    /// that started a little later, and while you talk on after the screen's last change.
    func testEveryMomentLinesUp() async throws {
        let offset = 0.2
        let recording = try await MadeUpRecording.make(in: folder, seconds: 4, screenSeconds: 2, webcamOffset: offset)
        XCTAssertEqual(recording.webcamOffset, offset)
        XCTAssertEqual(recording.voiceOffset, offset)
        var cut = Cut(id: 1, shots: [Shot(line: "p3", layout: .face), Shot(line: "p1", layout: .face), Shot(line: "p2", layout: .split, zoom: true)])
        cut.shots[2].speed = 1.3
        let plan = CutTimeline(cut: cut, lines: lines, hasFace: true)
        let made = try await CutAssembler.assemble(plan, recording: recording, mouse: .empty)
        let screen = try XCTUnwrap(made.asset.track(withTrackID: 1)), face = try XCTUnwrap(made.asset.track(withTrackID: 2))
        let voice = try XCTUnwrap(made.asset.track(withTrackID: 3))
        XCTAssertEqual(made.timeline.shots.map(\.hasFace), [true, true, true], "0.1 s without a camera is bridged")
        XCTAssertEqual(made.asset.duration.seconds, plan.duration, accuracy: 0.02)
        // About two seconds. A busy Mac loses pictures, and then macOS can store the last one a little shorter or longer.
        let screenEnd = try await AVURLAsset(url: recording.screen).loadTracks(withMediaType: .video)[0].load(.timeRange).end.seconds
        XCTAssertEqual(screenEnd, 2, accuracy: 0.5)

        for step in 0..<Int(plan.duration / 0.05) {
            let t = Double(step) * 0.05 + 0.011
            let shot = try XCTUnwrap(plan.shots.first { t < $0.end })
            let wanted = shot.line.start + (t - shot.start) * shot.speed
            // The screen's last picture stays once it has stopped changing.
            XCTAssertEqual(try XCTUnwrap(moment(screen, at: t), "screen at \(t)"), min(wanted, screenEnd), accuracy: 0.05)
            XCTAssertEqual(try XCTUnwrap(moment(face, at: t), "face at \(t)") + offset, max(wanted, offset), accuracy: 0.05)
            if wanted > offset + 0.02 {
                XCTAssertEqual(try XCTUnwrap(moment(voice, at: t), "voice at \(t)") + offset, wanted, accuracy: 0.02)
            }
        }
        let ends = made.video.instructions.map(\.timeRange)
        XCTAssertEqual(ends.first?.start, .zero)
        for (a, b) in zip(ends, ends.dropFirst()) { XCTAssertEqual(a.end, b.start, "no moment without a picture") }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(ends.last).end, made.asset.duration)
    }

    /// The camera and the voice of an older recording can start seconds before its screen video.
    func testTheFirstScreenPictureIsThereWhileYouTalkBeforeIt() async throws {
        let recording = try await MadeUpRecording.make(in: folder, seconds: 4, screenSeconds: 2, webcamOffset: -2)
        let early = [TakeLine(id: "p1", start: -1.8, end: -0.8, words: [SpokenWord(text: "Hello", start: -1.7, end: -1)], clicks: []),
                     TakeLine(id: "p2", start: -0.8, end: 1.2, words: [SpokenWord(text: "Look", start: -0.6, end: 1)], clicks: [])]
        let plan = CutTimeline(cut: Cut(id: 1, shots: early.map { Shot(line: $0.id, layout: .split) }), lines: early, hasFace: true)
        let made = try await CutAssembler.assemble(plan, recording: recording, mouse: .empty)
        let screen = try XCTUnwrap(made.asset.track(withTrackID: 1)), face = try XCTUnwrap(made.asset.track(withTrackID: 2))
        let voice = try XCTUnwrap(made.asset.track(withTrackID: 3))
        XCTAssertEqual(made.timeline.shots.map(\.hasFace), [true, true])
        for step in 0..<Int(plan.duration / 0.05) {
            let t = Double(step) * 0.05 + 0.011
            let shot = try XCTUnwrap(plan.shots.first { t < $0.end })
            let wanted = shot.line.start + t - shot.start
            XCTAssertEqual(try XCTUnwrap(moment(screen, at: t), "screen at \(t)"), max(wanted, 0), accuracy: 0.05)
            XCTAssertEqual(try XCTUnwrap(moment(face, at: t), "face at \(t)") - 2, wanted, accuracy: 0.02)
            XCTAssertEqual(try XCTUnwrap(moment(voice, at: t), "voice at \(t)") - 2, wanted, accuracy: 0.02)
        }
    }

    /// When the camera wasn't there for a line, the screen takes over instead of a black frame.
    func testTheScreenTakesOverWhenTheCameraWasOff() async throws {
        let recording = try await MadeUpRecording.make(in: folder, seconds: 4, webcamOffset: 2.4)
        let cut = Cut(id: 1, shots: lines.map { Shot(line: $0.id, layout: .face) })
        let made = try await CutAssembler.assemble(CutTimeline(cut: cut, lines: lines, hasFace: true), recording: recording, mouse: .empty)
        XCTAssertEqual(made.timeline.shots.map(\.hasFace), [false, false, true])
        XCTAssertEqual(made.timeline.shots.map(\.layout), [.alone, .alone, .face])
    }
}
