import AppKit
import ImageIO
import XCTest
@testable import CaptureOnly

/// The last step from start to finish, with a stand-in for Claude: one button makes the video, the texts, the
/// thumbnails and the folder, and that folder follows what you change. The recording, the Bin and the clipboard are
/// made up.
@MainActor
final class PostModelTests: XCTestCase {
    private var work: URL!
    private var thrownAway: URL!
    private var suite = ""
    private var defaults: UserDefaults!
    private let clipboard = NSPasteboard.withUniqueName()
    private let fm = FileManager.default

    override func setUp() async throws {
        work = Project.plain(try RedTeam.makeTempFolder("post-model"))
        thrownAway = Project.plain(try RedTeam.makeTempFolder("post-model-bin"))
        suite = "post-model-tests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        for folder in [work, thrownAway] { if let folder { try? fm.removeItem(at: folder) } }
        defaults.removePersistentDomain(forName: suite)
        clipboard.releaseGlobally()
    }

    private let lines = [
        TakeLine(id: "p1", start: 0.1, end: 1.1, words: [SpokenWord(text: "Hello", start: 0.2, end: 0.6)], clicks: []),
        TakeLine(id: "p2", start: 1.1, end: 2.5, words: [SpokenWord(text: "Click here", start: 1.3, end: 2)], clicks: [TakeClick(t: 1.8, x: 0.7, y: 0.4)]),
        TakeLine(id: "p3", start: 2.5, end: 3.7, words: [SpokenWord(text: "Bye", start: 2.8, end: 3.2)], clicks: []),
    ]

    private static let everything = #"""
        {"structured_output":{"shots":[],"broll":[],"fixes":[],"said":"I started from the minute it takes.","rule":"","ask":"How long did it take you?","post":{
        "topic":"Connect Claude to your files","titles":["Claude reads your files","Your files in Claude"],"pictureWords":["READ MY FILES","One minute"],
        "youTubeTitle":"How to connect Claude to your files","youTubeDescription":"You connect it once.\n\nThen you ask.","youTubeTags":"claude, files",
        "substackTitle":"Claude and your files","substackSubtitle":"Connect it once.","substackPost":"It took me [how long].\n\n[YouTube link]",
        "xPost":"Claude reads my files now.","promo1":"One minute.\n[YouTube link]","promo2":"Once is enough.\n[Substack link]","promo3":"What do you connect first?\n[YouTube link]"}}}
        """#

    private func names(_ folder: URL, _ part: String = "") -> [String] {
        ((try? fm.contentsOfDirectory(atPath: folder.appendingPathComponent(part).path)) ?? []).filter { $0 != ".DS_Store" }.sorted()
    }

    private func wait(for what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<1500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), "waited too long for \(what)")
    }

    /// Opens a made-up recording in a project, with a first cut of it.
    private func openRoom(_ claude: StandInClaude) async throws -> (room: DirectingModel, project: Project) {
        let project = try Project.make("Files", in: work), place = try project.newRecording(at: Date())
        let recording = try await MadeUpRecording.make(in: place.deletingLastPathComponent(), name: place.lastPathComponent)
        try DirectingFile(lines: lines, videos: [Video(id: 1, format: .wide, name: "Full size", cuts: [LocalCut.everything(lines: lines, hasFace: true, format: .wide)])])
            .write(forVideo: recording.screen)
        let room = DirectingModel(claude: claude, defaults: defaults, project: project, bin: RedTeam.bin(in: thrownAway))
        room.posting.clipboard = clipboard
        room.open(recording)
        try await wait(for: "the cut") { room.timeline != nil }
        return (room, project)
    }

    /// Until Claude has answered, the video is made and the folder has all of it.
    private func finish(_ room: DirectingModel) async throws {
        try await wait(for: "the texts and the video") { room.work == nil && room.exportProgress == nil && room.isMade }
        await room.posting.settle()
    }

    private func size(of picture: URL) throws -> [Int] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(picture as CFURL, nil)), about = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].compactMap { about[$0] as? Int }
    }

    func testOneButtonGetsEverythingReady() async throws {
        let claude = StandInClaude([Self.everything]), (room, project) = try await openRoom(claude), posting = room.posting
        posting.open()
        XCTAssertTrue(posting.isOpen)
        XCTAssertNil(posting.post)
        XCTAssertEqual(posting.channels, Post.Channel.allCases, "everywhere, until you say otherwise")
        XCTAssertEqual(posting.articles, [], "an article is up to you")
        XCTAssertEqual(claude.questions, [], "going there asks nothing")
        XCTAssertEqual(names(project.folder(.posts)), [], "and makes nothing")

        posting.getReady()
        XCTAssertEqual(room.work, .writing)
        XCTAssertNotNil(room.exportProgress, "the video is made at the same time")
        try await finish(room)
        XCTAssertNil(room.problem)
        XCTAssertNil(posting.problem)
        XCTAssertNil(posting.whereBusy)
        XCTAssertEqual(claude.questions.count, 1)
        let post = try XCTUnwrap(posting.post), screen = try XCTUnwrap(room.recording?.screen)
        XCTAssertEqual(post.missing, [])
        XCTAssertEqual([post.said, post.ask], ["I started from the minute it takes.", "How long did it take you?"])
        XCTAssertEqual(post.picture.words, "READ MY FILES")
        XCTAssertNotNil(post.picture.face)
        XCTAssertNotNil(post.picture.screen)
        XCTAssertFalse(posting.isAboutOlderCut)
        XCTAssertEqual(DirectingFile.load(forVideo: screen)?.videos.first?.post, post, "it is saved with the cuts")

        // Everything is in one folder, in the size that each place asks for.
        let folder = project.folder(.posts).appendingPathComponent("Connect Claude to your files", isDirectory: true)
        XCTAssertEqual(names(project.folder(.posts)), ["Connect Claude to your files"])
        XCTAssertEqual(posting.inside.folder, folder)
        XCTAssertEqual(names(folder), ["1 YouTube", "2 Substack", "3 X", "How to connect Claude to your files.mp4"])
        XCTAssertEqual(names(folder, "1 YouTube"), ["YouTube text.docx", "YouTube thumbnail.jpg"])
        XCTAssertEqual(names(folder, "2 Substack"), ["Substack post.docx", "Substack thumbnail.jpg"])
        XCTAssertEqual(names(folder, "3 X"), ["X posts.docx", "X thumbnail.jpg"])
        for (name, pixels) in [("1 YouTube/YouTube thumbnail.jpg", [3840, 2160]), ("2 Substack/Substack thumbnail.jpg", [1456, 1048]), ("3 X/X thumbnail.jpg", [1600, 900])] {
            let picture = folder.appendingPathComponent(name)
            XCTAssertEqual(try size(of: picture), pixels, name)
            XCTAssertLessThan(try Data(contentsOf: picture).count, 2_000_001, "also small enough for a phone")
            XCTAssertEqual(try RedTeam.permissions(picture), 0o600)
        }
        let finished = try XCTUnwrap(room.video.flatMap(project.finished))
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("How to connect Claude to your files.mp4")), try Data(contentsOf: finished))
        XCTAssertTrue(posting.hasNewestFilm)
        XCTAssertEqual(names(thrownAway), [])
        try await wait(for: "the pictures in the window") { !posting.isDrawing }
        XCTAssertEqual(Set(posting.pictures.keys), [.youTubePicture, .substackPicture, .xPicture])
        XCTAssertEqual(posting.looks.count, Post.Picture.Design.allCases.count)

        // Your steps in the cut can be taken back. What goes with the video stays.
        room.setCaptions(false)
        XCTAssertFalse(room.isMade)
        XCTAssertFalse(posting.hasNewestFilm, "the one in the folder is from before that")
        room.undo()
        XCTAssertEqual(room.video?.post, post)
        XCTAssertTrue(posting.hasNewestFilm)
    }

    func testTheFolderFollowsWhatYouChange() async throws {
        let (room, project) = try await openRoom(StandInClaude([Self.everything])), posting = room.posting
        posting.open()
        posting.getReady()
        try await finish(room)
        let folder = project.folder(.posts).appendingPathComponent("Connect Claude to your files", isDirectory: true)
        func bytes(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
        let text = try bytes("1 YouTube/YouTube text.docx"), picture = try bytes("1 YouTube/YouTube thumbnail.jpg"), posts = try bytes("3 X/X posts.docx")

        posting.set(.youTubeTitle, of: 1, to: "Claude reads your files")
        posting.setLink(.youTube, of: 1, to: " https://youtu.be/abc?si=follow ")
        await posting.settle()
        XCTAssertEqual(names(folder).last, "Claude reads your files.mp4", "the video is called after its title")
        XCTAssertNotEqual(try bytes("1 YouTube/YouTube text.docx"), text)
        XCTAssertNotEqual(try bytes("3 X/X posts.docx"), posts, "your link is in them")
        XCTAssertEqual(try bytes("1 YouTube/YouTube thumbnail.jpg"), picture, "nothing on it has changed")
        posting.setWords("ONE MINUTE", of: 1)
        posting.setPicture { $0.design = .window }
        await posting.settle()
        XCTAssertNotEqual(try bytes("1 YouTube/YouTube thumbnail.jpg"), picture)
        XCTAssertEqual(names(folder, "1 YouTube"), ["YouTube text.docx", "YouTube thumbnail.jpg"], "the new one takes the place of the old one")

        posting.setLink(.substack, of: 1, to: "not a link")
        XCTAssertNotNil(posting.problem)
        XCTAssertEqual(posting.post?.links, [.youTube: "https://youtu.be/abc"])

        // What you copy has your link in it, and an article keeps its shape.
        posting.copy(.promo1)
        XCTAssertEqual(clipboard.string(forType: .string), "One minute.\nhttps://youtu.be/abc")
        XCTAssertNil(clipboard.string(forType: .html))
        XCTAssertEqual(posting.copied, [.promo1])
        posting.copy(.substackPost)
        XCTAssertEqual(clipboard.string(forType: .html), Markup.html(Markup.blocks("It took me [how long].\n\nhttps://youtu.be/abc")))
        XCTAssertEqual(clipboard.string(forType: .string), "It took me [how long].\n\nhttps://youtu.be/abc")
        posting.fill("[how long]", with: "one minute")
        XCTAssertEqual(posting.post?.texts[.substackPost], "It took me one minute.\n\n[YouTube link]")
        XCTAssertEqual(posting.copied, [.promo1], "that one has to be copied again")

        // You gave the folder another name in Finder, so it is yours. Only you can say that there has to be a new one.
        await posting.settle()
        try fm.moveItem(at: folder, to: project.folder(.posts).appendingPathComponent("Mine"))
        posting.look()
        XCTAssertTrue(posting.isFolderGone)
        posting.set(.xPost, of: 1, to: "Something else")
        await posting.settle()
        XCTAssertEqual(names(project.folder(.posts)), ["Mine"])
        posting.makeFolderAgain()
        await posting.settle()
        XCTAssertEqual(names(project.folder(.posts)), ["Connect Claude to your files", "Mine"])
        XCTAssertEqual(names(folder), ["1 YouTube", "2 Substack", "3 X", "Claude reads your files.mp4"])
        XCTAssertFalse(posting.isFolderGone)
        XCTAssertTrue(posting.hasNewestFilm)
        XCTAssertNil(room.problem)
    }

    func testYourNotesAndWishes() async throws {
        let claude = StandInClaude([Self.everything, #"{"structured_output":{"shots":[],"broll":[],"fixes":[],"said":"Shorter.","rule":"Short posts","ask":"","post":{"promo1":"Short.\n[YouTube link]"}}}"#, "nonsense"])
        let (room, _) = try await openRoom(claude), posting = room.posting
        posting.setVoice("I write short.")
        posting.setFooter("https://example.com/me")
        posting.open()
        claude.isThinking = true
        posting.getReady()
        try await wait(for: "the question") { claude.questions.count == 1 }
        XCTAssertTrue(claude.questions[0].contains("I write short."))
        XCTAssertFalse(claude.questions[0].contains("example.com"), "your links stay here")
        // You have a better idea while Claude is still writing.
        posting.setWords("MY OWN WORDS", of: 1)
        claude.isThinking = false
        try await finish(room)
        XCTAssertEqual(posting.post?.picture.words, "MY OWN WORDS")
        XCTAssertEqual(posting.post?.picture.ideas, ["READ MY FILES", "One minute"])
        XCTAssertFalse(posting.canGoBack, "there was nothing before this")

        posting.draft = "Shorter\n\nLess hype"
        posting.sendNotes()
        XCTAssertEqual(room.work, .writing)
        try await wait(for: "the answer") { room.work == nil }
        XCTAssertTrue(claude.questions[1].contains("- Shorter\n- Less hype"))
        XCTAssertEqual(posting.post?.texts[.promo1], "Short.\n[YouTube link]")
        XCTAssertEqual(posting.post?.texts[.promo2], "Once is enough.\n[Substack link]", "the rest stays as it was")
        XCTAssertEqual(posting.post?.picture.words, "MY OWN WORDS")
        XCTAssertEqual(posting.wishes, ["Short posts"])
        XCTAssertEqual(posting.draft, "")
        XCTAssertTrue(posting.canGoBack)
        posting.goBack()
        XCTAssertEqual(posting.post?.texts[.promo1], "One minute.\n[YouTube link]")
        posting.goBack()
        XCTAssertEqual(posting.post?.texts[.promo1], "Short.\n[YouTube link]", "and forward again")

        // An answer that can't be used changes nothing, and your note is still there.
        let before = posting.post
        posting.draft = "Longer"
        posting.sendNotes()
        try await wait(for: "the answer") { room.work == nil }
        XCTAssertNotNil(room.problem)
        XCTAssertEqual(posting.post?.texts, before?.texts)
        XCTAssertEqual(posting.draft, "Longer")
        // What you told it is there the next time as well, until you take it out.
        await posting.settle()
        let next = DirectingModel(claude: claude, defaults: defaults).posting
        XCTAssertEqual([next.voice, next.footer], ["I write short.", "https://example.com/me"])
        XCTAssertEqual(next.wishes, ["Short posts"])
        next.forget("Short posts")
        XCTAssertEqual(next.wishes, [])
    }

    func testWhereYouPost() async throws {
        let claude = StandInClaude([Self.everything, ###"{"structured_output":{"shots":[],"broll":[],"fixes":[],"said":"","rule":"","ask":"","post":{"substackArticle":"## Step 1\n\nAsk it."}}}"###])
        let (room, project) = try await openRoom(claude), posting = room.posting
        posting.open()
        posting.setChannel(.x, false)
        XCTAssertEqual(posting.channels, [.youTube, .substack])
        posting.getReady()
        try await finish(room)
        let folder = project.folder(.posts).appendingPathComponent("Connect Claude to your files", isDirectory: true)
        XCTAssertEqual(names(folder), ["1 YouTube", "2 Substack", "How to connect Claude to your files.mp4"])
        XCTAssertFalse(claude.questions[0].contains("xPost"), "nobody writes what you don't need")

        // Later you want an article as well. Only that one is written.
        posting.setArticle(.substack, true)
        XCTAssertEqual(posting.post?.missing, [.substackArticle])
        XCTAssertEqual(claude.questions.count, 1, "it waits until you ask for it")
        posting.writeMissing()
        try await wait(for: "the article") { room.work == nil }
        await posting.settle()
        XCTAssertTrue(claude.questions[1].contains("- substackArticle:") && !claude.questions[1].contains("- youTubeTitle:"))
        XCTAssertEqual(names(folder, "2 Substack"), ["Substack article.docx", "Substack thumbnail.jpg"])
        XCTAssertEqual(names(thrownAway), ["Substack post.docx"])

        // One place always stays, and the next video starts with the same ones.
        posting.setChannel(.youTube, false)
        posting.setChannel(.substack, false)
        XCTAssertEqual(posting.channels, [.substack])
        await posting.settle()
        let next = DirectingModel(claude: claude, defaults: defaults).posting
        XCTAssertEqual([next.channels, next.articles], [[.substack], [.substack]])
    }

    /// The folder is still in the works when you close the recording.
    func testItIsFinishedWhenYouGoOnToSomethingElse() async throws {
        let (room, project) = try await openRoom(StandInClaude([Self.everything])), posting = room.posting
        posting.open()
        posting.getReady()
        try await wait(for: "the texts and the video") { room.work == nil && room.exportProgress == nil && room.isMade }
        XCTAssertEqual(posting.whereBusy, project)
        room.close()
        XCTAssertFalse(posting.isOpen)
        XCTAssertNil(posting.post)
        await posting.settle()
        XCTAssertNil(posting.whereBusy)
        let folder = project.folder(.posts).appendingPathComponent("Connect Claude to your files", isDirectory: true)
        XCTAssertEqual(names(folder), ["1 YouTube", "2 Substack", "3 X", "How to connect Claude to your files.mp4"])
        XCTAssertEqual(names(folder, "1 YouTube"), ["YouTube text.docx", "YouTube thumbnail.jpg"])
    }

    /// Nothing is asked when your Claude isn't connected, or while it is busy with something else.
    func testItWaitsForYourClaude() async throws {
        let claude = StandInClaude(["", Self.everything]), (room, _) = try await openRoom(claude), posting = room.posting
        posting.open()
        claude.isThinking = true
        room.addNote("Shorter")
        room.makeNextCut()
        try await wait(for: "the question") { claude.questions.count == 1 }
        posting.getReady()
        XCTAssertEqual(room.work, .cutting)
        XCTAssertNil(posting.post)
        XCTAssertNil(room.exportProgress)
        room.stopAsking()
        claude.isThinking = false
        room.claude.startOver()
        XCTAssertFalse(room.claudeReady)
        posting.getReady()
        XCTAssertNil(posting.post)
        XCTAssertEqual(claude.questions.count, 1)
    }

    /// What Pages and Word do with it, tried with the part of macOS that reads such documents.
    func testADocumentCanBeOpened() throws {
        var file = WordFile()
        file.add(.title, "Claude & your <files>")
        file.add(Markup.blocks("## Step 1\n\nSome **bold** words, and [a link](https://example.com/a).\n\n- one\n- two\n\n```\nYou are [ROLE].\n    Wait.\n```"))
        file.add(lines: "First line\nSecond line")
        let read = try NSAttributedString(data: file.data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil), text = read.string
        for words in ["Claude & your <files>", "Step 1", "Some bold words, and a link.", "one", "two", "You are [ROLE].", "    Wait.", "First line", "Second line"] { XCTAssertTrue(text.contains(words), "\(words) in \(text)") }
        func look(_ words: String) throws -> [NSAttributedString.Key: Any] { read.attributes(at: NSRange(try XCTUnwrap(text.range(of: words)), in: text).location, effectiveRange: nil) }
        XCTAssertTrue(try XCTUnwrap(look("bold")[.font] as? NSFont).fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertFalse(try XCTUnwrap(look("Some")[.font] as? NSFont).fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertGreaterThan(try XCTUnwrap(look("Step 1")[.font] as? NSFont).pointSize, try XCTUnwrap(look("Some")[.font] as? NSFont).pointSize)
        XCTAssertTrue(try XCTUnwrap(look("Step 1")[.font] as? NSFont).fontDescriptor.symbolicTraits.contains(.bold))
        // macOS itself forgets where a link goes, so that is looked up in the file.
        let inside = String(decoding: file.data, as: UTF8.self)
        XCTAssertTrue(inside.contains("<w:hyperlink r:id=\"link1\">"))
        XCTAssertTrue(inside.contains("Id=\"link1\" Type=\"\(Links.Word.office)/hyperlink\" Target=\"https://example.com/a\" TargetMode=\"External\""))
    }
}
