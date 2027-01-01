import Foundation
import XCTest
@testable import CaptureOnly

/// Music that makes room for your voice. Pure maths, no sound files.
final class SoundtrackTests: XCTestCase {
    private func line(_ id: String, _ start: Double, _ end: Double, said: ClosedRange<Double>? = nil, clicks: [Double] = []) -> TakeLine {
        TakeLine(id: id, start: start, end: end, words: said.map { [SpokenWord(text: "word", start: $0.lowerBound, end: $0.upperBound)] } ?? [],
                 clicks: clicks.map { TakeClick(t: $0, x: 0.5, y: 0.5) })
    }

    func testTheMusicGoesDownWhileYouTalk() throws {
        let take = [line("p1", 0, 4, said: 0.5...3), line("p2", 4, 10, clicks: [6]), line("p3", 10, 14, said: 10.4...13)]
        let shots = CutTimeline(cut: LocalCut.everything(lines: take, hasFace: true), lines: take, hasFace: true).shots
        let talk = Soundtrack.talk(in: shots, clipsWithSound: [])
        XCTAssertEqual(talk, [0.5...3, 10.4...13])
        let levels = Soundtrack.levels(talk: talk, duration: 14, under: 0.2, alone: 0.5)
        func gain(_ t: Double) -> Double { Soundtrack.gain(levels, at: t) }
        XCTAssertEqual(gain(0), 0, "it comes in softly")
        XCTAssertEqual(gain(14), 0, "and goes out softly")
        for t in [1.0, 2, 3.2, 10.4, 11, 12] { XCTAssertEqual(gain(t), 0.2, accuracy: 0.001, "under your voice at \(t)") }
        for t in [5.0, 8, 10] { XCTAssertEqual(gain(t), 0.5, accuracy: 0.001, "up while nobody talks, at \(t)") }
        for (a, b) in zip(levels, levels.dropFirst()) {
            XCTAssertLessThan(a.t, b.t)
            XCTAssertLessThan(abs(b.gain - a.gain) / (b.t - a.t), 1.3, "never a jump")
        }
    }

    func testShortPausesDoNotMakeItPump() {
        let take = [line("p1", 0, 2, said: 0.2...1.8), line("p2", 2.6, 4, said: 2.8...3.8)]
        let shots = CutTimeline(cut: LocalCut.everything(lines: take, hasFace: true), lines: take, hasFace: true).shots
        XCTAssertEqual(Soundtrack.talk(in: shots, clipsWithSound: []).count, 1)
        let clip = CutTimeline(cut: Cut(id: 1, shots: [Shot(line: "c1", layout: .face)]), lines: [line("c1", 0, 3)], hasFace: true).shots
        XCTAssertEqual(Soundtrack.talk(in: clip, clipsWithSound: ["c1"]), [0...3], "a clip with sound of its own counts as talking")
        XCTAssertEqual(Soundtrack.talk(in: clip, clipsWithSound: []), [])
    }

    /// The Mac's mixer stops the app when two volume changes overlap or go past 1.
    func testEveryPieceOfMusicHasLevelsInOrder() {
        let levels = Soundtrack.levels(talk: [2...30, 40...70], duration: 100, under: 0.3, alone: 1)
        for (song, overlap, fade) in [(48.0 + 4, 4.0, 0.0), (30, 1.5, 1.5), (0.8, 0.2, 0.2), (500, 1.5, 1.5)] {
            let pieces = Soundtrack.pieces(song: song, overlap: overlap, until: 100)
            XCTAssertEqual(pieces.first?.start, 0)
            XCTAssertEqual(pieces.last?.end ?? 0, 100, accuracy: overlap + 0.001)
            for (i, piece) in pieces.enumerated() {
                XCTAssertGreaterThan(piece.length, 0)
                XCTAssertLessThanOrEqual(piece.end, 100.0001)
                if i > 1 { XCTAssertGreaterThanOrEqual(piece.start, pieces[i - 2].end - 0.0001, "two tracks that take turns are enough") }
                let steps = Soundtrack.levels(for: piece, of: levels, fade: fade, isFirst: i == 0, isLast: i + 1 == pieces.count)
                for (a, b) in zip(steps, steps.dropFirst()) { XCTAssertLessThan(a.t, b.t) }
                XCTAssertTrue(steps.allSatisfy { (0...1).contains($0.gain) })
            }
        }
        XCTAssertEqual(Soundtrack.pieces(song: 0, overlap: 0, until: 10), [])
        XCTAssertEqual(Soundtrack.levels(talk: [], duration: 0, under: 1, alone: 1), [])
    }

    func testTheLoudnessSliderIsSetAgainstYourVoice() {
        // A quiet recording and a loud song: the song has to come down a lot.
        let quiet = Soundtrack.under(loudness: 0.4, voice: -30, music: -10), usual = Soundtrack.under(loudness: 0.4, voice: -20, music: -16)
        XCTAssertLessThan(quiet, usual)
        XCTAssertEqual(20 * log10(usual) - 16 - -20, -24, accuracy: 0.001, "24 dB under your voice")
        XCTAssertGreaterThan(Soundtrack.under(loudness: 1, voice: -20, music: -16), usual)
        XCTAssertEqual(Soundtrack.under(loudness: 1, voice: 0, music: -50), 1, "never made louder than the file is")
        XCTAssertLessThanOrEqual(Soundtrack.alone(under: 1), 1)
        XCTAssertNil(Loudness.typical([]))
        XCTAssertNil(Loudness.typical([Float](repeating: -90, count: 50)))
        XCTAssertEqual(Loudness.typical([Float](repeating: -90, count: 50) + [Float](repeating: -20, count: 50)) ?? 0, -20, accuracy: 0.01, "pauses don't count")
    }

    func testSoftSoundsNeverPileUp() {
        let take = [line("p1", 0, 3, said: 0.2...2), line("p2", 3, 8, said: 3.2...4, clicks: [4, 4.2, 6]), line("p3", 8, 12, said: 8.2...9)]
        var cut = LocalCut.everything(lines: take, hasFace: true)
        cut.shots[0].title = "Hello"
        cut.broll = [Broll(line: "p3", kind: .graphic, idea: "x", title: "X", use: true)]
        let effects = Soundtrack.effects(in: CutTimeline(cut: cut, lines: take, hasFace: true))
        XCTAssertEqual(effects.map(\.effect), [.tick, .click, .click, .sweep])
        XCTAssertEqual(effects.map(\.t), [0, 4, 6, 7.95])
    }
}
