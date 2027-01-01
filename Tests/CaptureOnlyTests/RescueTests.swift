@preconcurrency import AVFoundation
import XCTest
@testable import CaptureOnly

/// Recordings that end badly: a crash, a full drive and a drive that was unplugged. The files are
/// real, the pictures and the sound in them are made up.
final class RescueTests: XCTestCase {
    private var base: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        base = Project.plain(try RedTeam.makeTempFolder("rescue"))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: base)
    }

    private func makeFolder(_ name: String) throws -> URL {
        let folder = base.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return Project.plain(folder)
    }

    private func seconds(_ url: URL) async throws -> Double { try await AVURLAsset(url: url).load(.duration).seconds }

    /// Everything that is written while you record, with the app's own code.
    private struct Running {
        let screen: RecordingWriter
        let webcam: WebcamWriter
        let voice: MicSoundRouter

        init(_ url: URL, camera: Bool = true) throws {
            screen = try RecordingWriter(url: url, width: 640, height: 400)
            webcam = WebcamWriter(url: WebcamTrackInfo.videoURL(forVideo: url), audioPlan: WebcamAudioPlan(sampleRate: 48_000, channels: 1))
            let sound = MicTrackInfo.audioURL(forVideo: url)
            voice = camera ? MicSoundRouter(webcam: webcam, fallbackURL: sound) : MicSoundRouter(separateFile: sound)
        }

        /// Noise, because it takes the most room.
        static func noise() throws -> [CVPixelBuffer] {
            var random = SeededRandom(seed: 7)
            return try (0..<6).map { _ in
                try XCTUnwrap(RedTeam.sampleBuffer(pts: .zero, width: 640, height: 400) { _ in UInt8.random(in: 0...255, using: &random) }.imageBuffer)
            }
        }

        /// Returns early, with the time, when the screen can't be written anymore.
        @discardableResult
        func record(from start: Double = 0, to end: Double, noise: [CVPixelBuffer] = [], since began: Double = 200) async throws -> Double {
            for i in Int(start * 30)..<Int(end * 30) {
                if screen.problem != nil { return Double(i) / 30 }
                let t = CMTime(seconds: began + Double(i) / 30, preferredTimescale: 600)
                screen.append(noise.isEmpty ? try RedTeam.sampleBuffer(pts: t, width: 640, height: 400) { _ in 240 } : try RedTeam.sampleBuffer(pts: t, picture: noise[i % noise.count]))
                if voice.routedIntoWebcam { webcam.append(try RedTeam.sampleBuffer(pts: t, width: 320, height: 180) { _ in 100 }, hostTime: t) }
                voice.route(try RedTeam.audioBuffer(pts: t, frames: 1600), hostTime: t)
                try await Task.sleep(for: .milliseconds(3))
            }
            return end
        }
    }

    /// The files as they are in the middle of a recording, which is all there is after a crash.
    func testARecordingThatWasCutOffByACrash() async throws {
        let work = try makeFolder("Work"), after = base.appendingPathComponent("After", isDirectory: true)
        let project = try Project.make("Mine", in: work), screen = try project.newRecording()
        let running = try Running(screen)
        try await running.record(to: 25)
        try WebcamTrackInfo(offset: 0.25, bubble: WebcamBubbleSettings(), audio: WebcamAudioInfo(hasAudio: true)).write(to: WebcamTrackInfo.url(forVideo: screen))
        // One that had only just begun.
        let short = try project.newRecording(at: Date(timeIntervalSinceNow: 60))
        try Data("nothing yet".utf8).write(to: RecordingFiles.partialURL(for: short))
        try await Task.sleep(for: .seconds(1))
        try fm.copyItem(at: work, to: after)
        _ = await running.voice.finish()
        _ = try await running.screen.finish()
        _ = try await running.webcam.finish()

        let saved = await Rescue.recordings(in: after)
        XCTAssertEqual(saved.map(\.name), ["Mine"])
        let bin = base.appendingPathComponent("Bin", isDirectory: true)
        try fm.createDirectory(at: bin, withIntermediateDirectories: false)
        Project.tidy(after, bin: Bin { try FileManager.default.moveItem(at: $0, to: bin.appendingPathComponent($0.lastPathComponent)) })
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bin.path).count, 1, "what can't be opened isn't deleted for good")
        let recordings = try XCTUnwrap(Project.all(in: after).first).recordings
        XCTAssertEqual(recordings.count, 1)
        let recording = try XCTUnwrap(recordings.first), face = try XCTUnwrap(recording.webcam)
        XCTAssertEqual(recording.voice, face, "your voice is in the file with your face")
        XCTAssertEqual(recording.voiceOffset, 0.25)
        for file in [recording.screen, face] {
            let length = try await seconds(file)
            XCTAssertGreaterThanOrEqual(length, 10.5, "\(file.lastPathComponent): all but the last ten seconds or so")
            print("after a crash at 25 s, \(file.lastPathComponent) has \(length) s")
            XCTAssertEqual(try RedTeam.permissions(file), 0o600)
        }
        let sound = try await AVURLAsset(url: face).loadTracks(withMediaType: .audio)
        XCTAssertEqual(sound.count, 1)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: XCTUnwrap(Project.all(in: after).first).folder(.recordings).path), [screen.deletingLastPathComponent().lastPathComponent],
                       "the one with nothing in it is gone")

        // The one that wasn't cut off is whole.
        let whole = try await seconds(screen)
        XCTAssertEqual(whole, 25, accuracy: 0.2)
        let again = await Rescue.recordings(in: work)
        XCTAssertEqual(again, [])
    }

    /// With the camera off, your voice is in a file of its own.
    func testAVoiceThatWasCutOffByACrash() async throws {
        let work = try makeFolder("Work"), after = base.appendingPathComponent("After", isDirectory: true)
        let running = try Running(Project.make("Mine", in: work).newRecording(), camera: false)
        try await running.record(to: 25)
        try await Task.sleep(for: .seconds(1))
        try fm.copyItem(at: work, to: after)
        _ = try await running.screen.finish()
        let whole = await running.voice.finish()
        XCTAssertNotNil(whole.separateFile)

        let saved = await Rescue.recordings(in: after)
        let recording = try XCTUnwrap(saved.first?.recordings.first), voice = try XCTUnwrap(recording.voice)
        XCTAssertNil(recording.webcam)
        XCTAssertEqual(voice.pathExtension, "m4a")
        let length = try await seconds(voice)
        XCTAssertGreaterThanOrEqual(length, 10.5)
        print("after a crash at 25 s, your voice has \(length) s")
        XCTAssertEqual(try RedTeam.permissions(voice), 0o600)
    }

    func testAnotherFileIsNeverWrittenOver() async throws {
        let project = try Project.make("Mine", in: makeFolder("Work")), screen = try project.newRecording()
        try Data("a whole recording".utf8).write(to: screen)
        try Data("leftover".utf8).write(to: RecordingFiles.partialURL(for: screen))
        let saved = await Rescue.recordings(in: project.folder.deletingLastPathComponent())
        XCTAssertEqual(saved, [])
        XCTAssertEqual(try Data(contentsOf: screen), Data("a whole recording".utf8))
        // Through a link nothing is opened.
        let other = try project.newRecording(at: Date(timeIntervalSinceNow: 60)), secret = base.appendingPathComponent("secret.mov")
        try Data("x".utf8).write(to: secret)
        try fm.createSymbolicLink(at: RecordingFiles.partialURL(for: other), withDestinationURL: secret)
        let opens = await Rescue.opens(RecordingFiles.partialURL(for: other))
        XCTAssertFalse(opens)
    }

    // MARK: - A real drive

    /// A drive that is really a file, so it can fill up and go away.
    private struct TryDrive {
        let image: URL
        let place: URL

        init(in folder: URL, megabytes: Int) throws {
            image = folder.appendingPathComponent("drive.dmg")
            place = folder.appendingPathComponent("drive", isDirectory: true)
            try Self.run(["create", "-size", "\(megabytes)m", "-fs", "HFS+", "-volname", "Try", image.path])
            try plugIn()
        }

        func plugIn() throws { try Self.run(["attach", image.path, "-nobrowse", "-noautoopen", "-mountpoint", place.path]) }
        func unplug() throws { try Self.run(["detach", place.path, "-force"]) }

        private static func run(_ arguments: [String]) throws {
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            tool.arguments = arguments
            tool.standardOutput = FileHandle.nullDevice
            try tool.run()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0 else { throw XCTSkip("hdiutil \(arguments.first ?? "") didn't work") }
        }
    }

    private func onlyWhenAsked() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CAPTURE_ONLY_DRIVE"] == "1", "only when asked for: CAPTURE_ONLY_DRIVE=1")
    }

    func testAFullDrive() async throws {
        try onlyWhenAsked()
        let drive = try TryDrive(in: base, megabytes: 24)
        defer { try? drive.unplug() }
        print("how macOS shows it: \(FileManager.default.componentsToDisplay(forPath: drive.place.path) ?? []), \(Drive(of: drive.place))")
        XCTAssertNotEqual(Drive(of: drive.place).number, Drive(of: base).number)
        let project = try Project.make("Mine", in: drive.place), screen = try project.newRecording()
        let running = try Running(screen)
        let end = try await running.record(to: 90, noise: Running.noise())
        XCTAssertLessThan(end, 90, "the drive never got full")
        let problem = try XCTUnwrap(running.screen.problem)
        _ = await running.voice.finish()
        let finished = try await running.screen.finish()
        XCTAssertEqual(finished.cutShort, problem)
        let length = try await seconds(finished.url)
        print("the drive was full at \(end) s: \(problem) Saved: \(length) s")
        XCTAssertGreaterThan(length, 1)
        // The webcam file may still fit or not. Either way the app goes on.
        let face = try? await running.webcam.finish()
        if let face {
            let faceLength = try await seconds(face.url)
            print("your face: \(faceLength) s")
        }
        XCTAssertEqual(project.recordings.count, 1)
    }

    func testADriveThatWasUnplugged() async throws {
        try onlyWhenAsked()
        let drive = try TryDrive(in: base, megabytes: 60)
        let project = try Project.make("Mine", in: drive.place), screen = try project.newRecording()
        let running = try Running(screen)
        try await running.record(to: 14)
        try await Task.sleep(for: .seconds(1))
        try drive.unplug()
        let end = try await running.record(from: 14, to: 60)
        print("unplugged at 14 s, noticed at \(end) s: \(running.screen.problem ?? "not at all")")
        _ = await running.voice.finish()
        do {
            _ = try await running.screen.finish()
            XCTFail("there is nothing to save it on")
        } catch CaptureError.folderGone {} catch { XCTFail("it says: \(error.localizedDescription)") }
        _ = try? await running.webcam.finish()

        try drive.plugIn()
        defer { try? drive.unplug() }
        let saved = await Rescue.recordings(in: drive.place)
        XCTAssertEqual(saved.map(\.name), ["Mine"])
        let recording = try XCTUnwrap(saved.first?.recordings.first)
        let length = try await seconds(recording.screen)
        print("back again, with \(length) s of it")
        XCTAssertGreaterThan(length, 1)
    }
}
