import AVFoundation
import XCTest
@testable import CaptureOnly

/// Real speech to text on this Mac, of a made-up script read out by the Mac's own voice. Off
/// unless asked for, because it needs a speech model that macOS has already installed:
///
///     CAPTURE_ONLY_SPEECH=1 swift test --filter SpeechTests
final class SpeechTests: XCTestCase {
    func testTheMacsOwnVoiceBecomesTimedLines() async throws {
        guard ProcessInfo.processInfo.environment["CAPTURE_ONLY_SPEECH"] != nil else { throw XCTSkip("only when asked for") }
        let folder = try RedTeam.makeTempFolder("speech")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sound = folder.appendingPathComponent("said.m4a")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", sound.path, "--file-format=m4af", "--data-format=aac",
                         "Claude can read your files. [[slnc 1500]] So open settings, go to connectors, and press connect. [[slnc 900]] That is the whole thing."]
        try say.run()
        say.waitUntilExit()
        XCTAssertEqual(say.terminationStatus, 0)

        let length = try await AVURLAsset(url: sound).load(.duration).seconds
        let readiness = await Transcriber.readiness()
        XCTAssertEqual(readiness, .ready, "Settings says that this Mac can do it")
        let began = Date()
        let words = try await Transcriber.words(in: sound) { _ in }
        print("\(String(format: "%.1f", length)) s of sound took \(String(format: "%.1f", Date().timeIntervalSince(began))) s")
        let lines = LineMaker.lines(words: words, mouse: .empty, duration: length)
        for line in lines { print("\(String(format: "%.2f to %.2f", line.start, line.end)) | \(line.text)") }

        let text = words.map(\.text).joined(separator: " ").lowercased()
        for word in ["files", "settings", "whole"] { XCTAssertTrue(text.contains(word), "\(word) in: \(text)") }
        XCTAssertEqual(lines.count, 3, "one line for each sentence")
        for (a, b) in zip(words, words.dropFirst()) { XCTAssertLessThanOrEqual(a.start, b.start) }
        XCTAssertLessThan(try XCTUnwrap(words.last).end, length + 0.3)
        let longest = zip(words, words.dropFirst()).map { $1.start - $0.end }.max() ?? 0
        XCTAssertEqual(longest, 1.5, accuracy: 0.6, "the silence is where it was")
    }
}
