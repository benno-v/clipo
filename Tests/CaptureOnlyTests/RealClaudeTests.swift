import Foundation
import XCTest
@testable import CaptureOnly

/// Asks the real Claude for cuts of a made-up take, and prints them so a person can judge them.
/// Off unless asked for, because it uses a little of your Claude plan:
///
///     CAPTURE_ONLY_SCRIPTS=<folder> ./scripts/connect-claude.sh
///     CAPTURE_ONLY_ASK=<folder>/ask-claude.sh swift test --filter RealClaudeTests
///
/// CAPTURE_ONLY_VOICE=<text file> goes along as what you typed under How you write.
final class RealClaudeTests: XCTestCase {
    private enum Mouse { case still, click, points }

    /// A minute and a half with false starts, waiting, a barking dog, one line said twice and a name
    /// that the Mac misheard.
    private static let take: [(String, Double, Mouse)] = [
        ("Okay, is this recording? Yes, okay.", 3.1, .still),
        ("Hi, so today I want to talk about, um, projects in Claude.", 4.2, .still),
        ("Wait, let me start again.", 3, .still),
        ("If you paste the same background into Clog every single day, stop.", 5.5, .still),
        ("There's a feature called Projects, and it remembers all of that for you.", 4.8, .still),
        ("I'll show you how to set one up in about a minute.", 4, .still),
        ("So on the left here, click Projects.", 3.6, .click),
        ("Then press New project, top right.", 3.2, .click),
        ("", 2.4, .click),
        ("Give it a name. I'll call mine Weekly report.", 4.4, .click),
        ("Now, where is it, hang on, it's somewhere here.", 5, .points),
        ("Here it is. This box is for your instructions.", 4.9, .points),
        ("I tell it who I am, who reads the report, and how long it should be.", 6.2, .click),
        ("Then drag your files in here, like last month's report.", 4.1, .click),
        ("And press save. That's the whole setup.", 3.4, .click),
        ("My dog is barking, sorry about that, let me just close the door.", 5.8, .still),
        ("Now I open a chat in that project and type, write this week's report.", 5.2, .click),
        ("And look, it already knows the format. I didn't explain anything.", 4.6, .points),
        ("And look at that, it already knows the format, and I didn't explain a thing.", 5, .points),
        ("So set it up once, and stop repeating yourself.", 5.3, .still),
        ("That's it. Try it with one thing you do every week.", 3.9, .still),
        ("Okay, stop.", 2, .still),
    ]

    private static let lines: [TakeLine] = {
        var at = 0.0
        return take.enumerated().map { i, part in
            defer { at += part.1 }
            let place = TakeClick(t: at + part.1 * 0.6, x: 0.5, y: 0.5)
            return TakeLine(id: "p\(i + 1)", start: at, end: at + part.1, words: WordMaker.words(in: part.0, start: at + 0.1, end: at + part.1 - 0.2),
                            clicks: part.2 == .click ? [place] : [], rests: part.2 == .points ? [place] : [])
        }
    }()

    private func ask(_ job: CutPrompt.Job, lines: [TakeLine], clips: [Clip] = [], format: VideoFormat = .tall, after old: Cut, rules: [String] = [],
                     script: URL) async throws -> CutReply {
        let began = Date()
        let prompt = CutPrompt.text(job: job, lines: lines, clips: clips, format: format, cut: old, rules: rules, pausedOn: nil, hasFace: true)
        let reply = try ClaudeConnector.decode(await ClaudeConnector.run(script, input: Data(prompt.utf8), arguments: [CutPrompt.schema]))
        print("\n=== \(format.name): \(job), \(Int(Date().timeIntervalSince(began)))s of waiting, \(prompt.count) characters sent")
        return reply
    }

    private func show(_ cut: Cut, material: [TakeLine], clips: [Clip] = []) {
        print("\(Int(cut.duration(lines: material)))s of video")
        for shot in cut.shots {
            let said = clips.first { $0.id == shot.line }?.about ?? material.first { $0.id == shot.line }?.label ?? "?"
            print("\(shot.line) \(shot.layout.rawValue)\(shot.zoom ? " zoom" : "")\(shot.speed == 1 ? "" : " x\(shot.speed)")\(shot.title.isEmpty ? "" : " [\(shot.title)]")\(shot.chapter.isEmpty ? "" : " {\(shot.chapter)}") | \(said)")
        }
        for idea in cut.broll { print("b-roll \(idea.line) \(idea.kind.rawValue) \(idea.art.rawValue) use=\(idea.use)\(idea.clip.isEmpty ? "" : " clip=" + idea.clip) | \(idea.idea) | \(idea.title) | \(idea.items.joined(separator: " / "))") }
        print("said: \(cut.said)\nask: \(cut.ask)")
    }

    private func cut(_ job: CutPrompt.Job, lines: [TakeLine], clips: [Clip] = [], format: VideoFormat = .tall, after old: Cut, rules: [String] = [],
                     script: URL) async throws -> (cut: Cut, reply: CutReply) {
        let reply = try await ask(job, lines: lines, clips: clips, format: format, after: old, rules: rules, script: script)
        let material = lines + clips.map(\.line)
        let cut = try XCTUnwrap(reply.cut(after: old, id: old.id + 1, job: job, lines: material, hasFace: true), "nothing usable came back")
        show(cut, material: material, clips: clips)
        for fix in reply.fixes { print("fix \(fix.line) | \(fix.heard) > \(fix.meant)") }
        print("rule: \(reply.rule)")
        return (cut, reply)
    }

    private static let demo = Set(lines.filter(\.hasClick).map(\.id))

    private func check(_ cut: Cut) {
        let order = cut.shots.map(\.line).filter(Self.demo.contains).compactMap { Int($0.dropFirst()) }
        XCTAssertEqual(order, order.sorted(), "the steps of the demo stay in order")
        XCTAssertFalse(cut.shots.contains { Self.demo.contains($0.line) && $0.layout == .face }, "a click is never hidden")
        XCTAssertFalse(cut.said.isEmpty)
        XCTAssertFalse(cut.said.contains("fit this cut"), "every idea could be used: \(cut.said)")
        XCTAssertFalse(cut.said.contains("\u{2014}") || cut.said.range(of: "\\b[pc][0-9]+\\b", options: .regularExpression) != nil, cut.said)
    }

    /// The small question behind "Check it now" in Settings.
    func testTheCheckInSettings() async throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_ONLY_ASK"] else { throw XCTSkip("only when asked for") }
        let reply = try ClaudeConnector.decode(await ClaudeConnector.run(URL(fileURLWithPath: path), input: Data(CutPrompt.check.utf8), arguments: [CutPrompt.schema]))
        print("said: \(reply.said)")
        XCTAssertFalse(CutCheck.plain(reply.said, limit: 200).isEmpty)
        XCTAssertTrue(reply.shots.isEmpty)
        XCTAssertTrue(reply.fixes.isEmpty)
    }

    func testRealCutsOfAMadeUpTake() async throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_ONLY_ASK"] else { throw XCTSkip("only when asked for") }
        let script = URL(fileURLWithPath: path)
        let rough = LocalCut.everything(lines: Self.lines, hasFace: true)
        let first = try await cut(.firstCut, lines: Self.lines, after: rough, script: script)
        check(first.cut)
        let (lines, fixed) = CutCheck.putRight(first.reply.fixes, in: Self.lines)
        XCTAssertEqual(lines[3].text, "If you paste the same background into Claude every single day, stop.")
        XCTAssertEqual(fixed.map(\.line), ["p4"], "nothing else was misheard")
        let used = Set(first.cut.shots.map(\.line))
        for lost in ["p1", "p3", "p16", "p22"] { XCTAssertFalse(used.contains(lost), "\(lost) should be gone") }
        XCTAssertFalse(used.contains("p18") && used.contains("p19"), "said twice, kept once")
        XCTAssertGreaterThanOrEqual(first.cut.broll.count, 2)
        XCTAssertFalse(first.cut.broll.contains(where: \.use))

        let second = try await cut(.notes(["Under 30 seconds please", "More of the demo, less of me talking"]), lines: lines, after: first.cut, script: script)
        check(second.cut)
        XCTAssertLessThan(second.cut.duration(lines: lines), 33)

        let third = try await cut(.broll, lines: lines, after: second.cut, rules: [second.reply.rule], script: script)
        XCTAssertEqual(third.cut.shots, second.cut.shots)
        check(third.cut)
        XCTAssertGreaterThanOrEqual(third.cut.broll.count, 2)
    }

    func testARealFullSizeVideoAndItsShorts() async throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_ONLY_ASK"] else { throw XCTSkip("only when asked for") }
        let script = URL(fileURLWithPath: path)
        let clips = [Clip(id: "c1", file: "a.mov", about: "My desk on a Monday morning, with three reports open next to each other", seconds: 6)]
        let first = try await cut(.firstCut, lines: Self.lines, clips: clips, format: .wide, after: LocalCut.everything(lines: Self.lines, hasFace: true, format: .wide), script: script)
        check(first.cut)
        XCTAssertFalse(first.cut.shots[0].title.isEmpty, "an opening title")
        let shown = first.cut.shots.filter { Self.demo.contains($0.line) }
        XCTAssertGreaterThan(shown.filter { $0.layout == .screen }.count * 2, shown.count, "the demo mostly gets the whole picture")
        XCTAssertTrue(first.cut.shots.contains { $0.layout == .face })

        let second = try await cut(.notes(["Show my desk clip near the start", "Go to the whole screen sooner"]), lines: Self.lines, clips: clips, format: .wide, after: first.cut, script: script)
        check(second.cut)
        XCTAssertTrue(second.cut.shots.contains { $0.line == "c1" } || second.cut.broll.contains { $0.clip == "c1" && $0.use }, "the clip is in")

        let found = try await ask(.shorts, lines: Self.lines, clips: clips, format: .wide, after: second.cut, script: script)
        let shorts = found.shortVideos(lines: Self.lines + clips.map(\.line), hasFace: true, firstID: 2)
        XCTAssertGreaterThanOrEqual(shorts.count, 2)
        for video in shorts {
            print("\n--- \(video.name)")
            show(try XCTUnwrap(video.cut), material: Self.lines + clips.map(\.line), clips: clips)
            check(try XCTUnwrap(video.cut))
            XCTAssertEqual(video.format, .tall)
            XCTAssertLessThan(try XCTUnwrap(video.cut).duration(lines: Self.lines + clips.map(\.line)), 75)
        }
    }

    // MARK: Getting it ready to post

    private func write(_ job: PostPrompt.Job, for post: inout Post, _ cut: Cut, _ format: VideoFormat, script: URL) async throws {
        let voice = try ProcessInfo.processInfo.environment["CAPTURE_ONLY_VOICE"].map { try String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        let prompt = PostPrompt.text(job: job, post: post, cut: cut, lines: Self.lines, clips: [], format: format, hasFace: true, voice: voice, wishes: [])
        let began = Date(), reply = try ClaudeConnector.decode(await ClaudeConnector.run(script, input: Data(prompt.utf8), arguments: [CutPrompt.schema]))
        print("\n=== \(format.name): \(job), \(Int(Date().timeIntervalSince(began)))s of waiting, \(prompt.count) characters sent")
        let old = post
        XCTAssertTrue(post.take(try XCTUnwrap(reply.post, "nothing usable came back")))
        print("topic: \(post.topic)\nother titles: \(post.titles)\nwords on the picture: \(post.picture.ideas)\nsaid: \(reply.said)\nask: \(reply.ask)\nrule: \(reply.rule)")
        for slot in post.slots where post.texts[slot] != old.texts[slot] {
            let text = post.texts[slot] ?? ""
            print("\n--- \(slot.rawValue), \(slot.length(of: text)) long, \(text.split(whereSeparator: \.isWhitespace).count) words\n\(text)")
        }
    }

    private func check(_ post: Post) throws {
        XCTAssertEqual(post.missing, [], "every text is there")
        for slot in post.slots {
            let text = try XCTUnwrap(post.texts[slot])
            XCTAssertNil(slot.trouble(with: text), slot.rawValue)
            XCTAssertNil(text.range(of: "[\u{2013}\u{2014}]", options: .regularExpression), "a dash in \(slot.rawValue)")
            XCTAssertNil(text.range(of: "https?://|www\\.", options: .regularExpression), "a made-up link in \(slot.rawValue)")
        }
        XCTAssertLessThanOrEqual(post.slots.flatMap(post.gaps).count, 3)
        XCTAssertFalse(post.topic.isEmpty)
        XCTAssertGreaterThanOrEqual(post.picture.ideas.count, 3)
        for words in post.picture.ideas { XCTAssertLessThanOrEqual(words.count, 26, words) }
        for slot in [Post.Slot.xPost, .youTubeTitle, .youTubeDescription] { XCTAssertFalse(Post.Link.allCases.contains { post.texts[slot]?.contains($0.gap) == true }, "no link in \(slot.rawValue)") }
        for (slot, link) in zip(Post.Slot.promos, post.usefulLinks) { XCTAssertEqual(post.texts[slot]?.contains(link.gap), true, "\(slot.rawValue) brings people to \(link.name)") }
    }

    func testRealTextsForAVideo() async throws {
        guard let path = ProcessInfo.processInfo.environment["CAPTURE_ONLY_ASK"] else { throw XCTSkip("only when asked for") }
        let script = URL(fileURLWithPath: path)
        var video = LocalCut.everything(lines: Self.lines, hasFace: true, format: .wide), post = Post(articles: [.substack, .x])
        video.shots.removeAll { ["p1", "p2", "p3", "p11", "p16", "p18", "p22"].contains($0.line) }
        try await write(.everything, for: &post, video, .wide, script: script)
        try check(post)
        XCTAssertFalse(post.texts.values.contains { $0.contains("Clog") }, "misheard, so it is put right")

        let old = post
        try await write(.notes(["Make the title on YouTube shorter"]), for: &post, video, .wide, script: script)
        try check(post)
        XCTAssertLessThan(try XCTUnwrap(post.texts[.youTubeTitle]).count, try XCTUnwrap(old.texts[.youTubeTitle]).count)
        for slot in [Post.Slot.substackArticle, .xArticle, .youTubeDescription, .promo2] { XCTAssertEqual(post.texts[slot], old.texts[slot], "the note wasn't about \(slot.rawValue)") }

        // A short, without articles.
        var short = Post()
        try await write(.everything, for: &short, video, .tall, script: script)
        XCTAssertEqual(short.missing, [])
        for slot in short.slots { XCTAssertNil(slot.trouble(with: try XCTUnwrap(short.texts[slot])), slot.rawValue) }
    }
}
