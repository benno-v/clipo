import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import CaptureOnly

/// Full-size videos and shorts: how the picture is arranged, what is on screen when, and what
/// Claude reads and may answer. Pure rules, without any pictures or sound.
final class VideoFormatTests: XCTestCase {
    private func words(_ text: String, from start: Double) -> [SpokenWord] {
        text.split(separator: " ").enumerated().map { i, w in
            SpokenWord(text: String(w), start: start + Double(i) * 0.3, end: start + Double(i) * 0.3 + 0.27)
        }
    }

    /// Lines of five seconds, one after the other. A place is where something gets clicked.
    private func lines(_ places: [(Double, Double)?], each: Double = 5) -> [TakeLine] {
        places.enumerated().map { i, place in
            let start = Double(i) * each
            return TakeLine(id: "p\(i + 1)", start: start, end: start + each, words: words("one two three", from: start + 0.2),
                            clicks: place.map { [TakeClick(t: start + each / 2, x: $0.0, y: $0.1)] } ?? [])
        }
    }

    private func reply(_ json: String) throws -> CutReply {
        try ClaudeConnector.decode(Data(#"{"is_error":false,"structured_output":\#(json)}"#.utf8))
    }

    // MARK: The picture

    func testAFullSizeVideoGoesToTheWholeScreenWithYouInTheCorner() {
        let take = lines([nil, (0.5, 0.5), nil])
        XCTAssertEqual(LocalCut.everything(lines: take, hasFace: true, format: .wide).shots.map(\.layout), [.face, .screen, .face])
        XCTAssertEqual(LocalCut.everything(lines: take, hasFace: true, format: .tall).shots.map(\.layout), [.face, .split, .face])
        XCTAssertEqual(LocalCut.everything(lines: take, hasFace: false, format: .wide).shots.map(\.layout), [.alone, .alone, .alone])
        for format in VideoFormat.allCases {
            let frame = CGRect(origin: .zero, size: format.size)
            for layout in ShotLayout.allCases {
                let stage = Stage.of(RenderShot(line: take[1], layout: layout, start: 0, end: 5), in: format)
                XCTAssertEqual(stage.shown, layout == .alone ? 0 : 1)
                if stage.shown == 1 { XCTAssertTrue(frame.contains(stage.face), "\(format) \(layout)") }
                let caption = CGRect(x: stage.caption.x - stage.captionWidth / 2, y: stage.caption.y - 40, width: stage.captionWidth, height: 80)
                XCTAssertTrue(frame.insetBy(dx: 30, dy: 30).contains(caption), "captions stay on the picture")
                if layout == .screen { XCTAssertFalse(caption.intersects(stage.face), "captions never run over the small box") }
            }
        }
    }

    /// The box with your face moves to the other corner while it would hide what you click.
    func testTheSmallBoxMakesWay() {
        let take = lines([(0.3, 0.3), (0.95, 0.95), (0.2, 0.2), nil, (0.4, 0.4)])
        var shots = take.map { Shot(line: $0.id, layout: .screen) }
        shots[3].layout = .face
        var timeline = CutTimeline(cut: Cut(id: 1, shots: shots), lines: take, format: .wide, hasFace: true)
        timeline.makeWay(screen: CGSize(width: 3024, height: 1964), across: 1512)
        XCTAssertEqual(timeline.shots.map(\.boxOnLeft), [false, true, true, false, false], "it stays until you are back in full")
        for shot in timeline.shots where shot.layout == .screen {
            let stage = Stage.of(shot, in: .wide), place = shot.line.places[0]
            let view = Framing.view(for: shot, on: stage, format: .wide, screen: CGSize(width: 3024, height: 1964), across: 1512, at: place.t)
            let at = Framing.onFrame(CGPoint(x: place.x, y: place.y), view: view, pane: stage.pane, screen: CGSize(width: 3024, height: 1964))
            XCTAssertFalse(stage.face.contains(at), "\(shot.line.id)")
        }
    }

    /// The name of a step is at the top of the screen, unless you click there.
    func testWordsOnTopMakeWay() {
        let up = (0.2, 0.08), down = (0.2, 0.76), corner = (0.95, 0.95)
        func aside(_ places: [(Double, Double)], at t: Double = 2, _ format: VideoFormat = .wide, layout: ShotLayout = .screen, zoom: Bool = false) -> [Bool] {
            var take = lines([nil, nil])
            take[1].clicks = places.map { TakeClick(t: 5 + t, x: $0.0, y: $0.1) }
            let cut = Cut(id: 1, shots: [Shot(line: "p1", layout: .face), Shot(line: "p2", layout: layout, zoom: zoom, title: "Open the settings")])
            var timeline = CutTimeline(cut: cut, lines: take, format: format, hasFace: true)
            timeline.makeWay(screen: CGSize(width: 3024, height: 1964), across: 1512)
            return timeline.signs.map(\.aside)
        }
        XCTAssertEqual(aside([(0.5, 0.5)]), [false])
        XCTAssertEqual(aside([up]), [true])
        XCTAssertEqual(aside([up], at: 4.5), [false], "the words are gone by then")
        XCTAssertEqual(aside([up, down]), [false], "nowhere is better")
        XCTAssertEqual(aside([up, corner]), [false], "your small picture is down there")
        XCTAssertEqual(aside([(0.2, 0.12)], .tall, layout: .split, zoom: true), [true])
        XCTAssertEqual(aside([up], .tall, layout: .split), [false], "a short shows the whole screen lower down")
    }

    /// Letters that are a little smaller are fine when a title then needs fewer rows.
    func testTitlesAreSetInFewFullRows() {
        func font(_ size: Double) -> NSFont { .systemFont(ofSize: size, weight: .heavy) }
        var fewer = 0
        for title in ["Give Claude your whole desk", "It remembers so you don't have to", "Set up connectors once", "One thing a week", "Why bother"] {
            func rows(_ size: Double) -> [String] { Pen.wrap(title, font(size), width: 790) }
            let big = Pen.fit(title, 136, width: 790, rows: 5, font: font), few = Pen.fit(title, 136, width: 790, rows: 5, shrink: 0.68, font: font)
            XCTAssertLessThanOrEqual(rows(few).count, rows(big).count, title)
            XCTAssertGreaterThan(few, big * 0.65, title)
            XCTAssertTrue(rows(few).allSatisfy { Pen.width($0, font(few)) <= 790 }, title)
            XCTAssertEqual(rows(few).joined(separator: " "), title)
            if rows(few).count < rows(big).count { fewer += 1 }
        }
        XCTAssertGreaterThan(fewer, 0)
    }

    func testThePictureGlidesAndNeverPastItsEnd() throws {
        let take = lines([nil, (0.5, 0.5), nil])
        let timeline = CutTimeline(cut: LocalCut.everything(lines: take, hasFace: true, format: .wide), lines: take, format: .wide, hasFace: true)
        let face = Stage.of(timeline.shots[0], in: .wide), demo = Stage.of(timeline.shots[1], in: .wide)
        XCTAssertEqual(timeline.stage(0, at: 4.99), face)
        XCTAssertEqual(timeline.stage(1, at: 5).face, face.face, "it starts from where it was")
        let half = timeline.stage(1, at: 5.25).face
        XCTAssertTrue(half.width < face.face.width && half.width > demo.face.width)
        XCTAssertEqual(timeline.stage(1, at: 5 + Stage.glide), demo)
        var covered = LocalCut.everything(lines: take, hasFace: true, format: .wide)
        covered.broll = [Broll(line: "p2", kind: .closeup, idea: "near", use: true)]
        let hard = CutTimeline(cut: covered, lines: take, format: .wide, hasFace: true)
        XCTAssertNil(hard.before(1), "a close-up is a hard cut")
        XCTAssertNil(hard.before(2))
    }

    // MARK: Words on top

    func testTitlesChaptersAndYourNameTakeTurns() throws {
        let take = lines([nil, nil, (0.5, 0.5), nil, nil, nil])
        var cut = LocalCut.everything(lines: take, hasFace: true, format: .wide)
        cut.shots[0].title = "Set up a project"
        cut.shots[0].chapter = "Why"
        cut.shots[2].chapter = "Set it up"
        cut.shots[4].chapter = "Try it"
        cut.shots[4].title = "One thing a week"
        let look = Look(name: "Sam Example", role: "Makes things")
        let wide = CutTimeline(cut: cut, lines: take, format: .wide, hasFace: true, look: look)
        XCTAssertEqual(wide.signs.map(\.kind), [.opening, .name, .chapter(2), .chapter(3)])
        XCTAssertEqual(wide.signs.map(\.text), ["Set up a project", "Sam Example", "Set it up", "Try it"])
        XCTAssertEqual(wide.opening(at: 0), 1, "the title is there from the first picture, which is also the preview on YouTube")
        XCTAssertEqual(wide.opening(at: 6), 0)
        for (a, b) in zip(wide.signs, wide.signs.dropFirst()) { XCTAssertLessThan(a.end, b.start) }
        XCTAssertTrue(wide.signs.allSatisfy { $0.end <= wide.duration })
        let tall = CutTimeline(cut: cut, lines: take, format: .tall, hasFace: true, look: look)
        XCTAssertEqual(tall.signs.map(\.kind), [.opening, .title, .title], "a short has no chapters and no name")
        XCTAssertEqual(tall.chapters, [])
    }

    func testChaptersAreReadyForYouTube() {
        let take = lines([nil, nil, nil, nil, nil], each: 20)
        func list(_ chapters: [Int: String], _ format: VideoFormat = .wide) -> String? {
            var cut = LocalCut.everything(lines: take, hasFace: true, format: format)
            for (i, name) in chapters { cut.shots[i].chapter = name }
            return CutTimeline(cut: cut, lines: take, format: format, hasFace: true).chapterList
        }
        XCTAssertEqual(list([0: "Why", 1: "Set up", 4: "Use it"]), "0:00 Why\n0:20 Set up\n1:20 Use it")
        XCTAssertEqual(list([1: "Set up", 4: "Use it"]), "0:00 Intro\n0:20 Set up\n1:20 Use it", "YouTube wants the first at 0:00")
        XCTAssertNil(list([0: "Why", 1: "Set up"]), "YouTube wants at least three")
        XCTAssertNil(list([0: "Why", 1: "Set up", 4: "Use it"], .tall))
    }

    // MARK: Your own clips and changes

    func testAClipCanCoverALineOrPlayByItself() throws {
        let take = lines([nil, (0.5, 0.5), nil])
        let short = Clip(id: "c1", file: "Desk.mov", seconds: 2), long = Clip(id: "c2", file: "Street.mov", seconds: 9)
        var cut = LocalCut.everything(lines: take, hasFace: true, format: .wide)
        cut.shots.insert(Shot(line: "c2", layout: .face, head: 1, tail: 2), at: 1)
        cut.broll = [Broll(line: "p1", kind: .film, idea: "desk", use: true, clip: "c1"), Broll(line: "p2", kind: .film, idea: "street", use: true, clip: "c2")]
        let all = take + [short.line, long.line]
        cut.broll = CutCheck.broll(cut.broll, lines: all)
        XCTAssertEqual(cut.broll.count, 2, "your own clip may go over a click")
        let timeline = CutTimeline(cut: cut, lines: all, format: .wide, hasFace: true, forExport: true)
        XCTAssertEqual(timeline.shots.map(\.line.id), ["p1", "p1", "c2", "p2", "p3"])
        XCTAssertEqual(timeline.shots.map(\.clip), ["c1", "", "c2", "c2", ""], "a clip that is over gives the picture back")
        XCTAssertEqual(timeline.shots[0].end, 2)
        XCTAssertEqual(timeline.shots[1].line.start, 2, accuracy: 0.001)
        XCTAssertTrue(timeline.shots[1].continues)
        XCTAssertEqual(timeline.shots[2].line.start, 1)
        XCTAssertEqual(timeline.shots[2].end - timeline.shots[2].start, 6, accuracy: 0.001)
        XCTAssertEqual(timeline.duration, cut.duration(lines: all), accuracy: 0.001)

        // The file is gone: the video shows the normal shots instead.
        let without = CutTimeline(cut: cut, lines: take, format: .wide, hasFace: true, forExport: true)
        XCTAssertEqual(without.shots.map(\.clip), ["", "", ""])
        XCTAssertEqual(CutTimeline(cut: cut, lines: take, format: .wide, hasFace: true).shots.filter { $0.broll != nil }.count, 2, "while you work it says what is missing")
        // Nothing covers a clip, and a clip that isn't yours isn't one.
        XCTAssertEqual(CutCheck.broll([Broll(line: "c2", kind: .graphic, idea: "x"), Broll(line: "p1", kind: .film, idea: "x", clip: "c9")], lines: all).map(\.clip), [""])
    }

    func testTrimsStayInsideTheLine() {
        let line = lines([(0.5, 0.5)])[0], clip = Clip(id: "c1", file: "Desk.mov", seconds: 4).line
        func checked(_ head: Double, _ tail: Double, of line: TakeLine) -> [Double] {
            let shot = CutCheck.shots([Shot(line: line.id, layout: .face, head: head, tail: tail)], lines: [line])[0]
            return [shot.head, shot.tail]
        }
        XCTAssertEqual(checked(1, 1, of: line), [1, 1])
        XCTAssertEqual(checked(-9, -9, of: line), [-1, -1], "at most a second more")
        XCTAssertEqual(checked(-9, -9, of: clip), [0, 0], "there is nothing before or after a clip")
        XCTAssertEqual(checked(99, 99, of: line)[0], 4.7, accuracy: 0.001)
        XCTAssertEqual(checked(99, 99, of: line)[1], 0, accuracy: 0.001)
        XCTAssertEqual(checked(.nan, .infinity, of: line), [0, 0])
        let short = line.trimmed(by: Shot(line: "p1", layout: .face, head: 0.4, tail: 3))
        XCTAssertEqual(short.start, 0.4)
        XCTAssertEqual(short.end, 2)
        XCTAssertEqual(short.words.map(\.text), ["two", "three"], "no caption for a word that is gone")
        XCTAssertEqual(short.clicks, [])
    }

    func testChangingTheWordsKeepsTheirTimes() {
        let said = words("so we open clog now", from: 0)
        func new(_ text: String) -> [SpokenWord] { WordMaker.rewritten(said, to: text) }
        XCTAssertEqual(new("So we open Claude now").map(\.start), said.map(\.start))
        let longer = new("so we open Claude Code now")
        XCTAssertEqual(longer.map(\.text), ["so", "we", "open", "Claude", "Code", "now"])
        XCTAssertEqual(longer[3].start, said[3].start)
        XCTAssertEqual(longer[4].end, said[3].end, accuracy: 0.0001)
        XCTAssertEqual(longer[5], said[4])
        let added = new("so we open clog right now")
        XCTAssertEqual(added.count, 6)
        for (a, b) in zip(added, added.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start + 0.0001) }
        XCTAssertEqual(new("we open clog now"), Array(said.dropFirst()))
        XCTAssertEqual(new("so we open clog now thanks").last?.end ?? 0, said.last?.end ?? 1, accuracy: 0.0001)
        XCTAssertEqual(new("  "), said, "captions are switched off for the whole video, not here")
    }

    // MARK: Claude

    /// A long video would be a long list. Lines that look the same are one entry, both ways.
    func testStretchesOfLinesStandForEachLine() throws {
        let take = lines(Array(repeating: (0.5, 0.5), count: 9))
        var cut = LocalCut.everything(lines: take, hasFace: true, format: .wide)
        cut.shots[4].title = "Halfway"
        cut.shots[6].layout = .split
        cut.shots.remove(at: 1)
        let entries = CutPrompt.stretches(cut.shots, lines: take)
        XCTAssertEqual(entries.map(\.shot.line), ["p1", "p3", "p5", "p7", "p8"])
        XCTAssertEqual(entries.map(\.to), [nil, "p4", "p6", nil, "p9"])

        let answer = try reply(#"{"shots":[{"line":"p2","to":"p4","layout":"screen","zoom":true,"title":"Go"},{"line":"p6","to":"p5","layout":"face"},{"line":"p3","layout":"face"}],"said":"x"}"#)
        let next = try XCTUnwrap(answer.cut(after: cut, id: 2, job: .notes(["x"]), lines: take, hasFace: true))
        XCTAssertEqual(next.shots.map(\.line), ["p2", "p3", "p4", "p6"], "no line twice, and nothing backwards")
        XCTAssertEqual(next.shots.map(\.title), ["Go", "", "", ""])
        XCTAssertTrue(next.shots[1].zoom)
    }

    func testShortsComeOutOfAFullSizeVideo() throws {
        let take = lines([nil, (0.5, 0.5), nil, nil])
        let answer = try reply(#"""
            {"shots":[],"broll":[],"said":"","shorts":[{"name":"The trick","why":"It saves an hour.","shots":[{"line":"p3","layout":"face","title":"Do this"},{"line":"p2","layout":"split"}]},
             {"name":"","why":"","shots":[{"line":"p2","to":"p4","layout":"split"}]},{"name":"Nothing","why":"","shots":[{"line":"p9","layout":"face"}]}]}
            """#)
        let shorts = answer.shortVideos(lines: take, hasFace: true, firstID: 4)
        XCTAssertEqual(shorts.map(\.name), ["The trick", "Short"], "one without any line of yours is left out")
        XCTAssertEqual(shorts.map(\.id), [4, 5])
        XCTAssertTrue(shorts.allSatisfy { $0.format == .tall && $0.cuts.count == 1 })
        XCTAssertEqual(shorts[0].cuts[0].shots.map(\.line), ["p3", "p2"])
        XCTAssertEqual(shorts[0].cuts[0].said, "It saves an hour.")
        XCTAssertEqual(shorts[1].cuts[0].shots.map(\.line), ["p2", "p3", "p4"])
    }

    /// What you did by hand stays yours when Claude makes the next cut.
    func testYourOwnTrimsSurviveTheNextCut() throws {
        let take = lines([nil, nil])
        let old = Cut(id: 1, shots: [Shot(line: "p1", layout: .face, head: 0.5, tail: 0.2, mine: true), Shot(line: "p2", layout: .face, mine: true)])
        let answer = try reply(#"{"shots":[{"line":"p1","layout":"face"},{"line":"p2","layout":"split"}],"said":"x"}"#)
        let next = try XCTUnwrap(answer.cut(after: old, id: 2, job: .notes(["x"]), lines: take, hasFace: true))
        XCTAssertEqual(next.shots.map(\.head), [0.5, 0])
        XCTAssertEqual(next.shots.map(\.tail), [0.2, 0])
        XCTAssertEqual(next.shots.map(\.mine), [true, false], "Claude changed the second one")
    }

    /// Of your own clips, only what you wrote about them is sent.
    func testClipFileNamesAreNotSentToClaude() {
        let take = lines([nil, (0.5, 0.5)])
        let clips = [Clip(id: "c1", file: "Private holiday 7731.mov", about: "My desk from above", seconds: 4, hasSound: true),
                     Clip(id: "c2", file: "Secret client 8842.mp4", seconds: 3)]
        var cut = LocalCut.everything(lines: take, hasFace: true, format: .wide)
        cut.shots.append(Shot(line: "c2", layout: .face))
        for job in [CutPrompt.Job.firstCut, .notes(["Shorter"]), .broll, .shorts] {
            let text = CutPrompt.text(job: job, lines: take, clips: clips, format: .wide, cut: cut, rules: [], pausedOn: nil, hasFace: true)
            XCTAssertTrue(text.contains("c1 | 4.0s | My desk from above | has sound"))
            XCTAssertTrue(text.contains("c2 | 3.0s | (not described) | silent"))
            for secret in ["7731", "8842", ".mov", ".mp4"] { XCTAssertFalse(text.contains(secret), secret) }
        }
    }

    // MARK: Numbers in pictures

    func testNumbersCountUpTheWayYouWroteThem() throws {
        for (text, before, whole, half, after) in [("3 hours", "", "3", "2", "hours"), ("$1,200", "$", "1,200", "600", ""), ("R1 250", "R", "1 250", "625", ""),
                                                   ("3.5x", "", "3.5", "1.8", "x"), ("80%", "", "80", "40", "%")] {
            let figure = try XCTUnwrap(Figure(text), text)
            XCTAssertEqual([figure.before, figure.text(at: 1), figure.text(at: 0.5), figure.after], [before, whole, half, after])
        }
        XCTAssertNil(Figure("Hours"))
    }
}
