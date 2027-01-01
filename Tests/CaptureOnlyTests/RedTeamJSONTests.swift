import AVFoundation
import XCTest
@testable import CaptureOnly

/// Part 1: malformed, huge or hostile .cursor.json and .webcam.json files (the sidecars the app
/// writes, read with the reference readers an external tool can mirror), plus seeded mutation
/// fuzzing of valid ones. Expected: never a crash, bounded time and memory, every value clamped,
/// safe defaults. All files are made up, in a private temporary folder. (The app no longer reads
/// or writes .ssproject.json files, so those are not tested here.)
final class RedTeamJSONTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("json")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ data: Data, _ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func write(_ text: String, _ name: String) throws -> URL {
        try write(Data(text.utf8), name)
    }

    private func validCursorLog(samples: Int = 50) -> CursorLog {
        // One step at a time, because Xcode 26 gives up on this as one long expression.
        let moves = (0..<samples).map { (i: Int) -> CursorLog.Sample in
            let x = i * 7 % 1440, y = i * 3 % 900
            return CursorLog.Sample(t: Double(i) * 0.05, x: Double(x), y: Double(y))
        }
        return CursorLog(
            recordedAt: Date(timeIntervalSince1970: 1_700_000_000), source: "appKitMonitor",
            display: .init(id: 1, width: 1440, height: 900, scale: 2),
            video: .init(width: 2880, height: 1800),
            samples: moves,
            clicks: [CursorLog.Click(t: 0.5, x: 100, y: 100, button: .left, phase: .down, buttonNumber: 0),
                     CursorLog.Click(t: 0.6, x: 100, y: 100, button: .left, phase: .up, buttonNumber: 0)]
        )
    }

    private func validCursorJSON(samples: Int = 50) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(validCursorLog(samples: samples))
    }

    private func decodeCursor(_ data: Data) -> CursorLog? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CursorLog.self, from: data)
    }

    /// A decoded log can be written back and read again (no crash on odd values).
    private func assertCursorLogRoundTrips(_ log: CursorLog, _ context: String = "", line: UInt = #line) {
        let url = folder.appendingPathComponent("roundtrip.cursor.json")
        do {
            try log.write(to: url)
            let back = try CursorLog.load(from: url)
            XCTAssertEqual(back.samples.count, log.samples.count, context, line: line)
            XCTAssertEqual(back.clicks.count, log.clicks.count, context, line: line)
        } catch {
            // Values JSON cannot hold (NaN, infinity) are refused by the encoder: an error, not a crash.
        }
    }

    func testDeeplyNestedJSONIsRefusedWithoutCrashing() throws {
        // Deep nesting must not overflow the stack: the decoder gives up with an error.
        for depth in [100, 1_000, 100_000] {
            let arrays = #"{"samples":"# + String(repeating: "[", count: depth) + String(repeating: "]", count: depth) + "}"
            let objects = String(repeating: #"{"bubble":"#, count: depth) + "1" + String(repeating: "}", count: depth)
            for (name, text) in [("arrays", arrays), ("objects", objects)] {
                let cursorURL = try write(text, "nested-\(name)-\(depth).cursor.json")
                XCTAssertThrowsError(try CursorLog.load(from: cursorURL))
                let webcamURL = try write(text, "nested-\(name)-\(depth).webcam.json")
                XCTAssertThrowsError(try WebcamTrackInfo.load(from: webcamURL))
            }
        }
    }

    func testFilesAtAndOverTheSizeLimits() throws {
        // Exactly at the limit (valid JSON padded with spaces) is read; one byte more is refused.
        let body = Data("{}".utf8)
        for (name, limit) in [("c.cursor.json", JSONFileLimit.cursorLogBytes), ("w.webcam.json", JSONFileLimit.smallFileBytes)] {
            let atLimit = Data(repeating: 0x20, count: limit - body.count) + body
            let url = try write(atLimit, name)
            XCTAssertNoThrow(try JSONFileLimit.read(url, limit: limit))
            let over = try write(atLimit + Data([0x20]), "over-" + name)
            XCTAssertThrowsError(try JSONFileLimit.read(over, limit: limit)) { XCTAssertTrue($0 is JSONFileLimit.TooLarge) }
        }
        // A webcam timing file without an offset is refused.
        XCTAssertThrowsError(try WebcamTrackInfo.load(from: folder.appendingPathComponent("w.webcam.json")))
    }

    func testUnknownKeysAreIgnored() throws {
        let cursor = try String(data: validCursorJSON(samples: 3), encoding: .utf8)!
            .replacingOccurrences(of: "{\"clicks\"", with: "{\"keystrokes\":[\"secret\"],\"clicks\"")
        XCTAssertNotNil(decodeCursor(Data(cursor.utf8)))
        XCTAssertEqual(try WebcamTrackInfo.load(from: write(#"{"offset":0.25,"cameraName":"Ben's iPhone","x":[]}"#, "w.webcam.json")).offset, 0.25)
        let bubble = try WebcamTrackInfo.load(from: write(#"{"offset":0,"bubble":{"size":0.2,"hologram":true,"__proto__":{}}}"#, "b.webcam.json"))
        XCTAssertEqual(bubble.bubble?.size, 0.2)
    }

    // MARK: - Cursor logs

    func testHostileCursorLogsNeverCrash() throws {
        let valid = try validCursorJSON(samples: 20)
        var corpus: [Data] = [Data(), Data("{".utf8), Data("null".utf8), Data("[]".utf8),
                              Data(#"{"samples":"many"}"#.utf8), Data([0xC0, 0xAF, 0xFF])]
        for length in stride(from: 0, to: valid.count, by: 11) { corpus.append(valid.prefix(length)) }
        for (i, data) in corpus.enumerated() {
            let url = try write(data, "c\(i).cursor.json")
            if let log = try? CursorLog.load(from: url) { assertCursorLogRoundTrips(log, "case \(i)") }
        }

        // Hostile numbers in an otherwise valid log.
        var log = validCursorLog(samples: 10)
        log.samples += [.init(t: .nan, x: 1, y: 1), .init(t: 1, x: .infinity, y: 1), .init(t: 1, x: 1e300, y: -1e300),
                        .init(t: -1e300, x: 0, y: 0), .init(t: 1e300, x: 0, y: 0), .init(t: 0.2, x: 5, y: 5),
                        .init(t: 0.2, x: 6, y: 6), .init(t: 0.2, x: 7, y: 7)]   // duplicate times
        log.clicks += [.init(t: .nan, x: 0, y: 0, button: .left, phase: .down, buttonNumber: Int.max),
                       .init(t: 0.3, x: .infinity, y: 0, button: .other, phase: .up, buttonNumber: -1)]
        assertCursorLogRoundTrips(log)
        for display in [(0.0, 0.0), (-1, -1), (.nan, 900), (1e300, 1e300), (1e-300, 1e-300), (.infinity, 1)] {
            var bad = log
            bad.display.width = display.0
            bad.display.height = display.1
            assertCursorLogRoundTrips(bad, "display \(display)")
        }
    }

    func testHugeCursorLogsAreBoundedInTime() throws {
        // 200k samples through the real JSON loader.
        let json = try validCursorJSON(samples: 200_000)
        XCTAssertLessThan(json.count, JSONFileLimit.cursorLogBytes)
        let url = try write(json, "big.cursor.json")
        let loadSeconds = try RedTeam.time { _ = try CursorLog.load(from: url) }
        XCTAssertLessThan(loadSeconds, 20)
    }

    // MARK: - Webcam timing files

    func testHostileWebcamTimingFiles() throws {
        let cases = [#"{"offset":"soon"}"#, #"{"offset":null}"#, #"{"offset":1e400}"#, #"{"offset":-1e308}"#,
                     #"{"offset":[1]}"#, #"{}"#, "", "{", #"{"offset":0.5"#,
                     #"{"offset":0,"bubble":{"size":-1e308,"corner":7,"shape":null,"mirror":0}}"#,
                     #"{"offset":0,"bubble":{"size":1e400}}"#, #"{"offset":0,"version":"two","bubble":[]}"#]
        for (i, text) in cases.enumerated() {
            let url = try write(text, "w\(i).webcam.json")
            if let info = try? WebcamTrackInfo.load(from: url) {
                XCTAssertTrue(info.offset.isFinite, "case \(i)")
                if let b = info.bubble { XCTAssertTrue(WebcamBubbleSettings.sizeRange.contains(b.size), "case \(i)") }
                let sync = WebcamSync(offset: info.offset, webcamDuration: 5)
                for t in [-1e300, 0, 1, 1e300, .nan] {
                    if let w = sync.webcamTime(atVideoTime: t) { XCTAssertTrue((0...5).contains(w)) }
                }
            }
        }
        for (offset, duration) in [(Double.nan, 5.0), (0, .nan), (0, 0), (0, -1), (.infinity, 5), (1e308, 1e308)] {
            let sync = WebcamSync(offset: offset, webcamDuration: duration)
            for t in [-1.0, 0, 3, .nan, .infinity] {
                if let w = sync.webcamTime(atVideoTime: t) { XCTAssertTrue(w.isFinite) }
            }
        }
    }

    // MARK: - Seeded mutation fuzzing

    /// Mutates `data` a few times: flipped bytes, deleted or duplicated runs, and "interesting"
    /// tokens (huge numbers, wrong types, broken quotes) dropped in at random places.
    private func mutate(_ data: Data, using rng: inout SeededRandom) -> Data {
        var bytes = [UInt8](data)
        let tokens = ["1e308", "-1e308", "1e999", "-0", "NaN", "null", "true", "[]", "{}", "\"", "\\u0000",
                      "9999999999999999999999", "-1", "0.0000001", "\"\\ud800\"", ",", ":", "[[[[[[[["]
        for _ in 0..<Int.random(in: 1...4, using: &rng) where !bytes.isEmpty {
            let at = Int.random(in: 0..<bytes.count, using: &rng)
            switch Int.random(in: 0..<5, using: &rng) {
            case 0: bytes[at] ^= UInt8.random(in: 1...255, using: &rng)
            case 1: bytes.removeSubrange(at..<min(bytes.count, at + Int.random(in: 1...16, using: &rng)))
            case 2: bytes.insert(contentsOf: Array(tokens.randomElement(using: &rng)!.utf8), at: at)
            case 3:
                let end = min(bytes.count, at + Int.random(in: 1...32, using: &rng))
                bytes.insert(contentsOf: bytes[at..<end], at: at)
            default: bytes[at] = UInt8.random(in: 0...255, using: &rng)
            }
        }
        return Data(bytes)
    }

    func testSeededMutationFuzzOfCursorLogs() throws {
        var rng = SeededRandom(seed: 0x5EED_0002)
        let valid = try validCursorJSON(samples: 12)
        let seconds = RedTeam.time {
            for i in 0..<1500 {
                if let log = decodeCursor(mutate(valid, using: &rng)) { assertCursorLogRoundTrips(log, "iteration \(i)") }
            }
        }
        XCTAssertLessThan(seconds, 30)
    }

    func testSeededMutationFuzzOfWebcamTimingFiles() throws {
        var rng = SeededRandom(seed: 0x5EED_0003)
        let valid = try WebcamTrackInfo(offset: 0.125, bubble: WebcamBubbleSettings(corner: .topLeft, size: 0.3,
                                                                                    shape: .roundedRectangle, mirror: false)).encoded()
        var withBubble = 0
        for i in 0..<2000 {
            let url = folder.appendingPathComponent("fuzz.webcam.json")
            try mutate(valid, using: &rng).write(to: url)
            if let info = try? WebcamTrackInfo.load(from: url) {
                XCTAssertTrue(info.offset.isFinite, "iteration \(i)")
                if let b = info.bubble {
                    withBubble += 1
                    XCTAssertTrue(WebcamBubbleSettings.sizeRange.contains(b.size), "iteration \(i)")
                }
            }
        }
        XCTAssertGreaterThan(withBubble, 0, "some mutations keep a readable bubble")
    }
}
