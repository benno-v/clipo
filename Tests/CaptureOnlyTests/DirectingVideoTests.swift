import AVFoundation
import XCTest
@testable import CaptureOnly

/// A made-up recording turned into real videos, in both shapes.
final class DirectingVideoTests: XCTestCase {
    private var folder: URL!
    private var thrownAway: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("directing-video")
        thrownAway = try RedTeam.makeTempFolder("directing-video-bin")
    }

    override func tearDownWithError() throws {
        for place in [folder, thrownAway] { try? fm.removeItem(at: XCTUnwrap(place)) }
    }

    private func words(_ text: String, from start: Double) -> [SpokenWord] {
        text.split(separator: " ").enumerated().map { i, w in
            SpokenWord(text: String(w), start: start + Double(i) * 0.3, end: start + Double(i) * 0.3 + 0.27)
        }
    }

    private func line(_ id: String, _ start: Double, _ end: Double, clicks: [TakeClick] = [], text: String = "one two") -> TakeLine {
        TakeLine(id: id, start: start, end: end, words: words(text, from: start), clicks: clicks)
    }

    /// How loud a video's sound is between two moments: 0 is silent.
    private func loudness(of url: URL, from start: Double, to end: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                                                                             AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var total = 0.0, count = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = sample.dataBuffer else { continue }
            var values = [Float](repeating: 0, count: block.dataLength / 4)
            try values.withUnsafeMutableBytes { try block.copyDataBytes(to: $0) }
            total += values.reduce(0) { $0 + Double($1 * $1) }
            count += values.count
        }
        return (total / Double(max(count, 1))).squareRoot()
    }

    private func make(_ cut: Cut, _ format: VideoFormat, of recording: DirectableRecording, lines: [TakeLine], extras: Extras = Extras()) async throws -> (url: URL, timeline: CutTimeline) {
        let plan = CutTimeline(cut: cut, lines: lines, format: format, hasFace: true, forExport: true)
        let made = try await CutAssembler.assemble(plan, recording: recording, mouse: .empty, extras: extras)
        let valid = try await made.video.isValid(for: made.asset, timeRange: CMTimeRange(start: .zero, duration: made.asset.duration), validationDelegate: nil)
        XCTAssertTrue(valid)
        let url = try Project.earlier(in: folder).place(for: Video(id: 1, format: format, name: "x", cuts: [cut]), cut: cut.id, of: recording)
        try await CutExporter.export(made, to: url, old: RedTeam.bin(in: thrownAway)) { _ in }

        XCTAssertEqual(try RedTeam.permissions(url), 0o600, "readable only by you")
        let asset = AVURLAsset(url: url)
        let video = try await asset.loadTracks(withMediaType: .video), sound = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1)
        XCTAssertEqual(sound.count, 1)
        let size = try await XCTUnwrap(video.first).load(.naturalSize)
        XCTAssertEqual(size, format.size)
        let length = try await asset.load(.duration).seconds
        XCTAssertEqual(length, plan.duration, accuracy: 0.1)
        return (url, plan)
    }

    func testAShortAndTheRecordingStaysTheSame() async throws {
        let recording = try await MadeUpRecording.make(in: folder)
        XCTAssertNotNil(recording.webcam)
        XCTAssertEqual(recording.voice, recording.webcam)
        let before = try [recording.screen, XCTUnwrap(recording.webcam)].map { try Data(contentsOf: $0) }
        let lines = [line("p1", 0, 1), line("p2", 1, 2.5, clicks: [TakeClick(t: 1.8, x: 0.7, y: 0.4)]), line("p3", 2.5, 3.8)]
        let cut = Cut(id: 2, shots: [Shot(line: "p2", layout: .split, zoom: true, speed: 1.25), Shot(line: "p1", layout: .face), Shot(line: "p3", layout: .screen)])
        let (url, timeline) = try await make(cut, .tall, of: recording, lines: lines)

        XCTAssertEqual(url.lastPathComponent, "Recording T.short1.cut2.mp4")
        // The screen is above and the face below in the first shot, the face fills the second, and
        // the third has the screen with the face in a small box.
        let top = try await RedTeam.brightness(of: url, at: (60, 600)), below = try await RedTeam.brightness(of: url, at: (60, 1700)), box = try await RedTeam.brightness(of: url, at: (540, 1600))
        func frame(_ shot: Int, _ later: Double) -> Int { Int((timeline.shots[shot].start + later) * 30) }
        XCTAssertEqual(top[frame(0, 0.2)], 240, accuracy: 25)
        XCTAssertEqual(below[frame(0, 0.2)], 100, accuracy: 25)
        XCTAssertEqual(top[frame(1, 0.8)], 100, accuracy: 25)
        XCTAssertEqual(top[frame(2, 1)], 240, accuracy: 25)
        XCTAssertEqual(box[frame(2, 1)], 100, accuracy: 25)
        XCTAssertEqual(try [recording.screen, XCTUnwrap(recording.webcam)].map { try Data(contentsOf: $0) }, before, "never changed")
        XCTAssertFalse(try fm.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".") }, "nothing half made is left")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: thrownAway.path), [])
    }

    func testAFullSizeVideoWithYourOwnClipAndMusic() async throws {
        let recording = try await MadeUpRecording.make(in: folder)
        // A silent clip, all the same grey.
        let film = folder.appendingPathComponent("Clip.mov"), writer = try RecordingWriter(url: film, width: 640, height: 360)
        for i in 0..<75 {
            writer.append(try RedTeam.sampleBuffer(pts: CMTime(value: CMTimeValue(3000 + i), timescale: 30), width: 640, height: 360) { _ in 180 })
            try await Task.sleep(for: .milliseconds(3))
        }
        _ = try await writer.finish()
        let clip = Clip(id: "c1", file: "Clip.mov", seconds: 2.4)
        let lines = [line("p1", 0, 1.2), line("p2", 1.2, 2.4), line("p3", 2.4, 3.8), clip.line]
        let cut = Cut(id: 1, shots: [Shot(line: "p1", layout: .screen), Shot(line: "p2", layout: .split), Shot(line: "c1", layout: .face), Shot(line: "p3", layout: .face)])
        let song = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("assets/music/orbit.m4a")

        let quiet = try await make(cut, .wide, of: recording, lines: lines, extras: Extras(clips: ["c1": film]))
        XCTAssertEqual(quiet.url.lastPathComponent, "Recording T.full1.cut1.mp4")
        let (url, timeline) = quiet
        func frame(_ shot: Int, _ later: Double) -> Int { Int((timeline.shots[shot].start + later) * 30) }
        let left = try await RedTeam.brightness(of: url, at: (400, 540)), right = try await RedTeam.brightness(of: url, at: (1500, 540)), box = try await RedTeam.brightness(of: url, at: (1676, 886))
        XCTAssertEqual(left[frame(0, 1)], 240, accuracy: 25)
        XCTAssertEqual(box[frame(0, 1)], 100, accuracy: 25)
        XCTAssertEqual(left[frame(1, 1)], 240, accuracy: 25)
        XCTAssertEqual(right[frame(1, 1)], 100, accuracy: 25)
        XCTAssertEqual(left[frame(2, 1)], 180, accuracy: 25)
        XCTAssertEqual(left[frame(3, 1)], 100, accuracy: 25)

        // Nobody talks during the clip, so it is silent without music and not silent with it.
        let from = timeline.shots[2].start + 0.9, to = timeline.shots[2].end - 0.4
        let without = try await loudness(of: url, from: from, to: to)
        let louder = try await make(cut, .wide, of: recording, lines: lines, extras: Extras(clips: ["c1": film], song: .init(file: song, loop: 48, loudness: 1)))
        XCTAssertEqual(louder.url, url)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: thrownAway.path), [url.lastPathComponent], "the one from before is in the Bin")
        let with = try await loudness(of: louder.url, from: from, to: to), talking = try await loudness(of: louder.url, from: 0.3, to: 1)
        XCTAssertLessThan(without, 0.001)
        XCTAssertGreaterThan(with, 0.004)
        XCTAssertGreaterThan(talking, with, "the music stays under your voice")
    }

    func testUnfinishedVideosAreCleanedUp() throws {
        XCTAssertTrue(RecordingFiles.isPartialFile(URL(fileURLWithPath: "/x/Recording A.full1.cut1.partial.mp4")))
        XCTAssertFalse(RecordingFiles.isPartialFile(URL(fileURLWithPath: "/x/Recording A.full1.cut1.mp4")))
    }
}
