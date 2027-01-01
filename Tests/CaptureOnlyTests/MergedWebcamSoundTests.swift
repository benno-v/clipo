import AVFoundation
import XCTest
@testable import CaptureOnly

// Milestone 13: the microphone's sound goes into the webcam file when the webcam is on.
// Nothing here uses a real camera or microphone or asks for any permission: pictures and sound
// are made up (`RedTeam.sampleBuffer`, `RedTeam.audioBuffer`), stamped with known times, and
// written by the app's real writers into a private temporary folder.

/// Feeds a made-up recording: pictures every 1/30 s and sound blocks every 1/50 s, in time order.
/// Times are host-clock seconds. Sound blocks carry their own "device clock" timestamps
/// (`soundClockShift` seconds away from the host clock), like a real microphone.
private struct SyntheticRecording {
    var pictureStart = 1000.0
    var pictureEnd = 1002.0
    var soundStart = 1000.1
    var soundEnd = 1002.0
    var sampleRate = 48_000.0
    var channels = 1
    var soundClockShift = -900.0

    func play(picture: (CMSampleBuffer, CMTime) -> Void, sound: (CMSampleBuffer, CMTime) -> Void) async throws {
        let blockFrames = Int(sampleRate / 50)
        var events: [(time: Double, isPicture: Bool, index: Int)] = []
        var i = 0
        while pictureStart + Double(i) / 30 < pictureEnd - 1e-9 {
            events.append((pictureStart + Double(i) / 30, true, i)); i += 1
        }
        i = 0
        while soundStart + Double(i * blockFrames) / sampleRate < soundEnd - 1e-9 {
            events.append((soundStart + Double(i * blockFrames) / sampleRate, false, i)); i += 1
        }
        events.sort { $0.time < $1.time }
        for (n, event) in events.enumerated() {
            if event.isPicture {
                let host = CMTime(seconds: event.time, preferredTimescale: 90_000)
                picture(try RedTeam.sampleBuffer(pts: host, width: 160, height: 120), host)
            } else {
                // Sample-exact timing: host time and device-clock time of this block.
                let firstFrame = CMTimeValue((soundStart * sampleRate).rounded()) + CMTimeValue(event.index * blockFrames)
                let host = CMTime(value: firstFrame, timescale: CMTimeScale(sampleRate))
                let device = CMTimeAdd(host, CMTime(seconds: soundClockShift, preferredTimescale: CMTimeScale(sampleRate)))
                sound(try RedTeam.audioBuffer(pts: device, frames: blockFrames, sampleRate: sampleRate, channels: channels), host)
            }
            if n % 4 == 0 { try await Task.sleep(for: .milliseconds(1)) }
        }
    }
}

final class MergedWebcamSoundTests: XCTestCase {
    private var root: URL!
    private var recordings: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = try RedTeam.makeTempFolder("merged")
        recordings = root.appendingPathComponent("recordings", isDirectory: true)
        try RecordingFiles.prepareRecordingsFolder(at: recordings)
        XCTAssertFalse(RecordingFiles.isInside(recordings, folder: RedTeam.realRecordingsFolder))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    private var screen: URL { recordings.appendingPathComponent("Recording 2026-12-16 at 15.38.00.mov") }
    private var webcamURL: URL { WebcamTrackInfo.videoURL(forVideo: screen) }
    private var micURL: URL { MicTrackInfo.audioURL(forVideo: screen) }
    private let mono48k = WebcamAudioPlan(sampleRate: 48_000, channels: 1)

    private func tracks(_ url: URL) async throws -> (video: [AVAssetTrack], audio: [AVAssetTrack], all: Int) {
        let asset = AVURLAsset(url: url)
        return (try await asset.loadTracks(withMediaType: .video), try await asset.loadTracks(withMediaType: .audio),
                try await asset.load(.tracks).count)
    }

    /// Where a track's first real media sits on the file's timeline (after any empty edit).
    private func mediaStart(_ track: AVAssetTrack) async throws -> Double {
        let segments = try await track.load(.segments)
        let firstReal = try XCTUnwrap(segments.first { !$0.isEmpty })
        return firstReal.timeMapping.target.start.seconds
    }

    private func mediaEnd(_ track: AVAssetTrack) async throws -> Double {
        try await track.load(.timeRange).end.seconds
    }

    private func folderContents() throws -> Set<String> {
        Set(try fm.contentsOfDirectory(atPath: recordings.path))
    }

    // MARK: Webcam on + microphone

    /// Exactly one video and one sound track, on the same timeline: the sound starts 0.1 s
    /// after the first picture (as it did on the host clock), although its own timestamps were
    /// on a different device clock.
    func testMergedFileHasOneVideoAndOneSoundTrackInSync() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        let router = MicSoundRouter(webcam: writer, fallbackURL: micURL)
        try await SyntheticRecording().play(picture: { writer.append($0, hostTime: $1) },
                                            sound: { router.route($0, hostTime: $1) })
        let sound = await router.finish()
        XCTAssertNil(sound.separateFile)
        XCTAssertNil(sound.separateFileProblem)
        let finished = try await writer.finish()

        XCTAssertEqual(finished.startHostTime, 1000, accuracy: 0.0001, "file time 0 = first picture")
        let audio = try XCTUnwrap(finished.audio)
        XCTAssertEqual(audio.startInFile, 0.1, accuracy: 0.0005, "the sound started 0.1 s after the first picture")
        XCTAssertEqual(audio.sampleRate, 48_000)
        XCTAssertEqual(audio.channels, 1)
        XCTAssertFalse(audio.endedEarly)
        XCTAssertFalse(finished.pictureEndedEarly)

        let t = try await tracks(webcamURL)
        XCTAssertEqual(t.video.count, 1)
        XCTAssertEqual(t.audio.count, 1)
        XCTAssertEqual(t.all, 2, "exactly one picture track and one sound track")
        let videoTrack = try XCTUnwrap(t.video.first), audioTrack = try XCTUnwrap(t.audio.first)
        let videoStart = try await mediaStart(videoTrack)
        let soundStart = try await mediaStart(audioTrack)
        XCTAssertEqual(videoStart, 0, accuracy: 0.001)
        XCTAssertEqual(soundStart, 0.1, accuracy: 0.005, "sound placed 0.1 s in, as on the host clock")
        let videoEnd = try await mediaEnd(videoTrack)
        let soundEnd = try await mediaEnd(audioTrack)
        XCTAssertEqual(videoEnd, 2.0, accuracy: 0.05)
        XCTAssertEqual(soundEnd, 2.0, accuracy: 0.05, "picture and sound end together")
        let format = try await audioTrack.load(.formatDescriptions).first
        let asbd = try XCTUnwrap(format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee })
        XCTAssertEqual(asbd.mFormatID, kAudioFormatMPEG4AAC)
        XCTAssertEqual(asbd.mSampleRate, 48_000)

        XCTAssertEqual(try RedTeam.permissions(webcamURL), 0o600)
        XCTAssertEqual(try folderContents(), [webcamURL.lastPathComponent], "no separate .mic.m4a, no leftovers")
    }

    /// The microphone delivers another format than planned (44.1 kHz stereo instead of 48 kHz
    /// mono): AVAssetWriter converts it, nothing is lost.
    func testOtherMicrophoneFormatsAreConverted() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        var recording = SyntheticRecording()
        recording.sampleRate = 44_100
        recording.channels = 2
        recording.soundStart = 1000.0
        recording.pictureEnd = 1001.0
        recording.soundEnd = 1001.0
        try await recording.play(picture: { writer.append($0, hostTime: $1) },
                                 sound: { XCTAssertTrue(writer.appendSound($0, hostTime: $1)) })
        let finished = try await writer.finish()
        XCTAssertNotNil(finished.audio)
        let t = try await tracks(webcamURL)
        XCTAssertEqual(t.audio.count, 1)
        let soundEnd = try await mediaEnd(try XCTUnwrap(t.audio.first))
        XCTAssertEqual(soundEnd, 1.0, accuracy: 0.05)
    }

    // MARK: Microphone Off

    func testMicOffGivesVideoOnlyWebcamFile() async throws {
        let writer = WebcamWriter(url: webcamURL)   // no sound plan
        try await SyntheticRecording().play(picture: { writer.append($0, hostTime: $1) }, sound: { _, _ in })
        XCTAssertFalse(writer.appendSound(try RedTeam.audioBuffer(pts: .zero, frames: 480), hostTime: .zero),
                       "a webcam file without a sound plan never takes sound")
        let finished = try await writer.finish()
        XCTAssertNil(finished.audio)
        let t = try await tracks(webcamURL)
        XCTAssertEqual(t.video.count, 1)
        XCTAssertEqual(t.audio.count, 0, "no sound track")
        XCTAssertEqual(t.all, 1)
        XCTAssertEqual(WebcamAudioInfo(track: finished.audio), .noSound)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: WebcamTrackInfo(offset: 0.02, audio: .noSound).encoded()) as? [String: Any])
        XCTAssertEqual(json["audio"] as? [String: Bool], ["hasAudio": false])
        XCTAssertEqual(try folderContents(), [webcamURL.lastPathComponent])
    }

    // MARK: Microphone on, webcam off

    func testMicOnWithWebcamOffGivesSeparateMicFile() async throws {
        let router = MicSoundRouter(separateFile: micURL)
        XCTAssertFalse(router.routedIntoWebcam)
        try await SyntheticRecording().play(picture: { _, _ in }, sound: { router.route($0, hostTime: $1) })
        let sound = await router.finish()
        let separate = try XCTUnwrap(sound.separateFile)
        XCTAssertEqual(separate.url, micURL)
        XCTAssertEqual(separate.startHostTime, 1000.1, accuracy: 0.0001)
        try MicTrackInfo(offset: separate.startHostTime - 1000, sampleRate: separate.sampleRate, channels: separate.channels)
            .write(to: MicTrackInfo.url(forVideo: screen))
        let t = try await tracks(micURL)
        XCTAssertEqual(t.audio.count, 1)
        XCTAssertEqual(t.video.count, 0)
        XCTAssertEqual(try RedTeam.permissions(micURL), 0o600)
        XCTAssertEqual(try folderContents(), [micURL.lastPathComponent, MicTrackInfo.url(forVideo: screen).lastPathComponent],
                       "a .mic.m4a and .mic.json, no webcam file")
    }

    // MARK: Problems mid-recording

    /// Microphone unplugged after 0.5 s: the webcam keeps recording all its pictures and the
    /// sound so far is kept in the same file.
    func testMicUnpluggedMidRecordingKeepsPictureAndSoundSoFar() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        var recording = SyntheticRecording()
        recording.soundStart = 1000.0
        recording.soundEnd = 1000.5
        recording.pictureEnd = 1004.0
        var pictures = 0
        try await recording.play(picture: { writer.append($0, hostTime: $1); pictures += 1 },
                                 sound: { XCTAssertTrue(writer.appendSound($0, hostTime: $1)) })
        let finished = try await writer.finish()
        let audio = try XCTUnwrap(finished.audio)
        XCTAssertTrue(audio.endedEarly)
        let t = try await tracks(webcamURL)
        let videoTrack = try XCTUnwrap(t.video.first), audioTrack = try XCTUnwrap(t.audio.first)
        let videoEnd = try await mediaEnd(videoTrack)
        let soundEnd = try await mediaEnd(audioTrack)
        XCTAssertEqual(videoEnd, 4.0, accuracy: 0.05, "the picture carries on")
        XCTAssertEqual(soundEnd, 0.5, accuracy: 0.05, "the sound so far is kept")
        let frames = try await videoTrack.load(.nominalFrameRate)
        XCTAssertGreaterThan(Double(frames) * videoEnd, Double(pictures) * 0.9, "pictures were not held back by the missing sound")
    }

    /// Camera unplugged after 1 s: the sound carries on in the webcam file until the end; no
    /// sound is lost and no separate file is needed.
    func testWebcamLostMidRecordingSoundCarriesOnInTheWebcamFile() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        let router = MicSoundRouter(webcam: writer, fallbackURL: micURL)
        var recording = SyntheticRecording()
        recording.pictureEnd = 1001.0
        recording.soundStart = 1000.0
        recording.soundEnd = 1004.0
        try await recording.play(picture: { writer.append($0, hostTime: $1) }, sound: { router.route($0, hostTime: $1) })
        let sound = await router.finish()
        XCTAssertNil(sound.separateFile, "the sound stayed in the webcam file")
        XCTAssertFalse(router.movedToSeparateFile)
        let finished = try await writer.finish()
        XCTAssertTrue(finished.pictureEndedEarly)
        let t = try await tracks(webcamURL)
        let videoEnd = try await mediaEnd(try XCTUnwrap(t.video.first))
        let soundEnd = try await mediaEnd(try XCTUnwrap(t.audio.first))
        XCTAssertEqual(videoEnd, 1.0, accuracy: 0.05)
        XCTAssertEqual(soundEnd, 4.0, accuracy: 0.05, "all the sound is in the webcam file")
        XCTAssertEqual(try folderContents(), [webcamURL.lastPathComponent])
    }

    /// The camera never sends a picture: after a second the sound moves to a separate .mic.m4a,
    /// starting with the sound held so far, so none of it is lost. The empty webcam file is
    /// removed.
    func testWebcamWithoutPicturesHandsAllTheSoundToASeparateFile() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        let router = MicSoundRouter(webcam: writer, fallbackURL: micURL)
        var recording = SyntheticRecording()
        recording.soundStart = 1000.0
        recording.soundEnd = 1003.0
        var moves = 0
        try await recording.play(picture: { _, _ in }, sound: { if router.route($0, hostTime: $1) { moves += 1 } })
        XCTAssertEqual(moves, 1, "moved once, and the window is told once")
        XCTAssertTrue(router.movedToSeparateFile)
        let sound = await router.finish()
        let separate = try XCTUnwrap(sound.separateFile)
        XCTAssertTrue(sound.routedIntoWebcam)
        XCTAssertEqual(separate.startHostTime, 1000.0, accuracy: 0.0001, "starts with the very first sound")
        let duration = try await AVURLAsset(url: micURL).load(.duration).seconds
        XCTAssertEqual(duration, 3.0, accuracy: 0.1, "no sound lost")
        do {
            _ = try await writer.finish()
            XCTFail("no picture: no webcam file")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("No webcam frames"), error.localizedDescription)
        }
        XCTAssertEqual(try folderContents(), [micURL.lastPathComponent], "only the separate sound file, no partials")
    }

    /// The sound track was closed (no sound for over 2 s) and then sound comes back: the rest
    /// goes to a separate file instead of being dropped.
    func testSoundComingBackAfterItsTrackClosedGoesToASeparateFile() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        let router = MicSoundRouter(webcam: writer, fallbackURL: micURL)
        var first = SyntheticRecording()
        first.soundStart = 1000.0
        first.soundEnd = 1000.5
        first.pictureEnd = 1003.0
        try await first.play(picture: { writer.append($0, hostTime: $1) }, sound: { router.route($0, hostTime: $1) })
        var later = SyntheticRecording()
        later.pictureStart = 1003.0
        later.pictureEnd = 1004.0
        later.soundStart = 1003.0
        later.soundEnd = 1004.0
        try await later.play(picture: { writer.append($0, hostTime: $1) }, sound: { router.route($0, hostTime: $1) })
        XCTAssertTrue(router.movedToSeparateFile)
        let sound = await router.finish()
        let separate = try XCTUnwrap(sound.separateFile)
        XCTAssertEqual(separate.startHostTime, 1003.0, accuracy: 0.0001)
        let finished = try await writer.finish()
        XCTAssertEqual(try XCTUnwrap(finished.audio).endedEarly, true, "the first part is in the webcam file")
        XCTAssertEqual(try folderContents(), [webcamURL.lastPathComponent, micURL.lastPathComponent])
    }

    /// Sound planned but none ever arrives (permission taken away at the last moment): the
    /// webcam video is still saved, and says it has no sound.
    func testSoundPlannedButNeverArrivingStillSavesTheVideo() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        var recording = SyntheticRecording()
        recording.pictureEnd = 1003.0
        try await recording.play(picture: { writer.append($0, hostTime: $1) }, sound: { _, _ in })
        let finished = try await writer.finish()
        XCTAssertNil(finished.audio)
        XCTAssertEqual(WebcamAudioInfo(track: finished.audio), .noSound)
        let t = try await tracks(webcamURL)
        XCTAssertEqual(t.video.count, 1)
        let noSound = try await t.audio.asyncAllEmpty()
        XCTAssertTrue(noSound, "no sound in the file")
    }

    func testCancelledMergedRecordingLeavesNothing() async throws {
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        let router = MicSoundRouter(webcam: writer, fallbackURL: micURL)
        var recording = SyntheticRecording()
        recording.pictureEnd = 1000.5
        recording.soundEnd = 1000.5
        try await recording.play(picture: { writer.append($0, hostTime: $1) }, sound: { router.route($0, hostTime: $1) })
        router.cancel()
        writer.cancel()
        // Anything arriving after cancelling is ignored.
        writer.append(try RedTeam.sampleBuffer(pts: CMTime(seconds: 1001, preferredTimescale: 600)), hostTime: CMTime(seconds: 1001, preferredTimescale: 600))
        XCTAssertEqual(try folderContents(), [])
    }

    /// A link planted at the webcam file's final name is never written through.
    func testLinkAtTheWebcamFileNameIsRefused() async throws {
        let outside = root.appendingPathComponent("outside.mov")
        try Data("keep me".utf8).write(to: outside)
        try fm.createSymbolicLink(at: webcamURL, withDestinationURL: outside)
        let writer = WebcamWriter(url: webcamURL, audioPlan: mono48k)
        var recording = SyntheticRecording()
        recording.pictureEnd = 1000.5
        recording.soundEnd = 1000.5
        try await recording.play(picture: { writer.append($0, hostTime: $1) }, sound: { writer.appendSound($0, hostTime: $1) })
        do {
            _ = try await writer.finish()
            XCTFail("a link at the final name must be refused")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("link"), error.localizedDescription)
        }
        XCTAssertEqual(fm.contents(atPath: outside.path), Data("keep me".utf8))
        XCTAssertTrue(fm.fileExists(atPath: writer.partialURL.path), "your recording is still there")
    }

    func testLeftoverPartialWebcamFileIsCleanedAtLaunch() throws {
        let partial = RecordingFiles.partialURL(for: webcamURL)
        XCTAssertEqual(partial.lastPathComponent, "Recording 2026-12-16 at 15.38.00.webcam.partial.mov")
        try Data("x".utf8).write(to: partial)
        try Data("x".utf8).write(to: webcamURL)
        let emptyTemp = root.appendingPathComponent("tmp", isDirectory: true)
        try fm.createDirectory(at: emptyTemp, withIntermediateDirectories: true)
        RecordingFiles.cleanUpAtLaunch(folder: recordings, temporaryFolder: emptyTemp, bin: RedTeam.bin(in: emptyTemp))
        XCTAssertFalse(fm.fileExists(atPath: partial.path))
        XCTAssertTrue(fm.fileExists(atPath: webcamURL.path), "finished files are never deleted")
    }

    func testAudioPlanIsMadeSafe() {
        XCTAssertEqual(WebcamAudioPlan(sampleRate: .nan, channels: 0), WebcamAudioPlan(sampleRate: 48_000, channels: 1))
        XCTAssertEqual(WebcamAudioPlan(sampleRate: 44_100, channels: 6).channels, 2)
        XCTAssertEqual(WebcamAudioPlan(sampleRate: 1e9, channels: 1).sampleRate, 48_000)
    }
}

private extension Array where Element == AVAssetTrack {
    /// True if there are no tracks, or none of them holds any media.
    func asyncAllEmpty() async throws -> Bool {
        for track in self where try await track.load(.timeRange).duration.seconds > 0.001 { return false }
        return true
    }
}

// MARK: - The version-3 .webcam.json

final class WebcamTimingV3Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("webcam-v3")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String) throws -> URL {
        let url = folder.appendingPathComponent("x.webcam.json")
        try Data(text.utf8).write(to: url)
        return url
    }

    func testVersion3RoundTripWithAudio() throws {
        let url = folder.appendingPathComponent("r.webcam.json")
        let audio = WebcamAudioInfo(hasAudio: true, sampleRate: 48_000, channels: 1, offset: 0.012)
        try WebcamTrackInfo(offset: 0.034, bubble: WebcamBubbleSettings(), audio: audio).write(to: url)
        XCTAssertEqual(try RedTeam.permissions(url), 0o600)
        let back = try WebcamTrackInfo.load(from: url)
        XCTAssertEqual(back.version, 3)
        XCTAssertEqual(back.offset, 0.034)
        XCTAssertEqual(back.audio, audio)
        XCTAssertEqual(back.bubble, WebcamBubbleSettings())

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, 3)
        XCTAssertTrue((json["timeBase"] as? String)?.contains("start of the webcam file") == true)
        let a = try XCTUnwrap(json["audio"] as? [String: Any])
        XCTAssertEqual(a["hasAudio"] as? Bool, true)
        XCTAssertEqual(a["sampleRate"] as? Double, 48_000)
        XCTAssertEqual(a["channels"] as? Int, 1)
        XCTAssertEqual(a["offset"] as? Double, 0.012)
        XCTAssertEqual(Set(a.keys), ["hasAudio", "sampleRate", "channels", "offset"])
        let note = try XCTUnwrap(json["audioNote"] as? String)
        XCTAssertTrue(note.contains("do not") && note.contains("shift"), "the note says the sound is already placed")
        XCTAssertTrue(note.contains("screen"), note)
        XCTAssertEqual(Set(json.keys), ["version", "timeBase", "offset", "bubble", "bubbleNote", "audio", "audioNote"])
        // No device names.
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("cameraName") || text.contains("deviceName") || text.contains("microphoneName"))
    }

    func testZeroOffsetIsLeftOutAndTrackConversion() throws {
        let zero = WebcamAudioInfo(track: WebcamAudioTrack(sampleRate: 44_100, channels: 2, startInFile: 0, endedEarly: false))
        XCTAssertEqual(zero, WebcamAudioInfo(hasAudio: true, sampleRate: 44_100, channels: 2))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: WebcamTrackInfo(offset: 0, audio: zero).encoded()) as? [String: Any])
        XCTAssertNil((json["audio"] as? [String: Any])?["offset"], "an offset of zero is not written")
        // Without an audio section (not known), no audio keys at all.
        let none = try XCTUnwrap(JSONSerialization.jsonObject(with: WebcamTrackInfo(offset: 0).encoded()) as? [String: Any])
        XCTAssertNil(none["audio"])
        XCTAssertNil(none["audioNote"])
    }

    /// Files written by older versions still load: version 1 (offset only, maybe a camera
    /// name) and version 2 (with bubble). They have no audio section.
    func testVersionOneAndTwoFilesStillLoad() throws {
        let v1 = try WebcamTrackInfo.load(from: write(#"{"cameraName":"Ben's iPhone Camera","offset":0.25,"timeBase":"x","version":1}"#))
        XCTAssertEqual(v1.version, 1)
        XCTAssertEqual(v1.offset, 0.25)
        XCTAssertNil(v1.bubble)
        XCTAssertNil(v1.audio)
        let v2 = try WebcamTrackInfo.load(from: write("""
            {"version":2,"timeBase":"offset = seconds from the first screen frame to the first webcam frame","offset":-0.04,
             "bubble":{"corner":"topLeft","size":0.18,"shape":"circle","mirror":false,"margin":0.04},"bubbleNote":"Metadata only"}
            """))
        XCTAssertEqual(v2.version, 2)
        XCTAssertEqual(v2.offset, -0.04)
        XCTAssertEqual(v2.bubble, WebcamBubbleSettings(corner: .topLeft, size: 0.18, shape: .circle, mirror: false))
        XCTAssertNil(v2.audio, "older files have no audio section")
    }

    func testAudioValuesAreValidated() throws {
        let cases: [(String, WebcamAudioInfo?)] = [
            (#"{"hasAudio":true,"sampleRate":48000,"channels":2,"offset":0.01}"#,
             WebcamAudioInfo(hasAudio: true, sampleRate: 48_000, channels: 2, offset: 0.01)),
            (#"{"hasAudio":true,"sampleRate":-1,"channels":99,"offset":1e308}"#, WebcamAudioInfo(hasAudio: true)),
            (#"{"hasAudio":true,"sampleRate":"fast","channels":1.5,"offset":"soon"}"#, WebcamAudioInfo(hasAudio: true)),
            (#"{"hasAudio":false,"sampleRate":48000,"channels":1,"offset":0.2}"#, .noSound),
            (#"{"hasAudio":"yes"}"#, nil),
            (#"{"sampleRate":48000}"#, nil),
            (#""audio""#, nil), ("[]", nil), ("null", nil), ("7", nil),
            (#"{"hasAudio":true,"offset":0}"#, WebcamAudioInfo(hasAudio: true)),
            (#"{"hasAudio":true,"offset":-3601}"#, WebcamAudioInfo(hasAudio: true)),
        ]
        for (audio, expected) in cases {
            let url = try write(#"{"version":3,"offset":0.1,"audio":"# + audio + "}")
            let info = try WebcamTrackInfo.load(from: url)
            XCTAssertEqual(info.audio, expected, audio)
            XCTAssertEqual(info.offset, 0.1, "a damaged audio section never loses the offset: \(audio)")
            if let a = info.audio {
                if let r = a.sampleRate { XCTAssertTrue(MicTrackInfo.sampleRateRange.contains(r)) }
                if let c = a.channels { XCTAssertTrue(MicTrackInfo.channelRange.contains(c)) }
                if let o = a.offset { XCTAssertTrue(o.isFinite && o != 0 && abs(o) <= MicTrackInfo.maxStoredOffset) }
                if !a.hasAudio { XCTAssertEqual(a, .noSound) }
            }
        }
        // A newer version with extra keys still loads what it can.
        let future = try WebcamTrackInfo.load(from: write(#"{"version":9,"offset":0.2,"audio":{"hasAudio":true,"codec":"opus"},"x":[1]}"#))
        XCTAssertEqual(future.version, 9)
        XCTAssertEqual(future.audio, WebcamAudioInfo(hasAudio: true))
    }

    func testSizeLimitAndLinksAreRefused() throws {
        let big = folder.appendingPathComponent("big.webcam.json")
        XCTAssertTrue(FileManager.default.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(JSONFileLimit.smallFileBytes + 1))
        try handle.close()
        XCTAssertThrowsError(try WebcamTrackInfo.load(from: big)) { XCTAssertTrue($0 is JSONFileLimit.TooLarge) }
        let link = folder.appendingPathComponent("link.webcam.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: try write(#"{"offset":1}"#))
        XCTAssertThrowsError(try WebcamTrackInfo.load(from: link)) { XCTAssertTrue($0 is JSONFileLimit.NotAFile) }
        XCTAssertThrowsError(try WebcamTrackInfo(offset: 0, audio: .noSound).write(to: link)) {
            XCTAssertTrue($0 is RecordingFiles.LinkRefused)
        }
    }

    /// Seeded mutations of a valid version-3 file: never a crash, and whatever loads is in range.
    func testSeededMutationFuzzOfVersion3Files() throws {
        let valid = try WebcamTrackInfo(offset: 0.05, bubble: WebcamBubbleSettings(),
                                        audio: WebcamAudioInfo(hasAudio: true, sampleRate: 48_000, channels: 2, offset: 0.01)).encoded()
        var random = SeededRandom(seed: 13)
        let interesting: [UInt8] = Array(#"{}[]":,-.0123456789eEtrufalsn"#.utf8) + [0, 0xFF, 0x80]
        var loaded = 0
        for _ in 0..<3000 {
            var bytes = [UInt8](valid)
            for _ in 0..<Int.random(in: 1...6, using: &random) {
                let i = Int.random(in: 0..<bytes.count, using: &random)
                switch Int.random(in: 0..<3, using: &random) {
                case 0: bytes[i] = interesting.randomElement(using: &random)!
                case 1: bytes.remove(at: i)
                default: bytes.insert(interesting.randomElement(using: &random)!, at: i)
                }
                if bytes.isEmpty { bytes = [0x7B] }
            }
            guard let info = try? WebcamTrackInfo.decode(Data(bytes)) else { continue }
            loaded += 1
            XCTAssertTrue(info.offset.isFinite)
            if let a = info.audio {
                if let r = a.sampleRate { XCTAssertTrue(r.isFinite && MicTrackInfo.sampleRateRange.contains(r)) }
                if let c = a.channels { XCTAssertTrue(MicTrackInfo.channelRange.contains(c)) }
                if let o = a.offset { XCTAssertTrue(o.isFinite && abs(o) <= MicTrackInfo.maxStoredOffset) }
            }
            if let b = info.bubble { XCTAssertTrue(WebcamBubbleSettings.sizeRange.contains(b.size)) }
        }
        XCTAssertGreaterThan(loaded, 50, "some mutations still load, so the checks above ran")
    }
}

// MARK: - The new name and the recordings folder

final class CaptureOnlyNameTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = try RedTeam.makeTempFolder("name")
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    func testEarlierRecordingsAreInMoviesCaptureOnly() {
        let folder = RecordingFiles.earlierFolder
        XCTAssertEqual(folder.lastPathComponent, "CaptureOnly")
        XCTAssertEqual(folder.deletingLastPathComponent().lastPathComponent, "Movies")
    }

    /// The new folder is created owner-only (0700) and a link in its place is refused, with the
    /// place it points to left alone.
    func testRecordingsFolderIsOwnerOnlyAndLinksAreRefused() throws {
        let movies = root.appendingPathComponent("Movies", isDirectory: true)
        try fm.createDirectory(at: movies, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: movies.path)
        let folder = movies.appendingPathComponent("CaptureOnly", isDirectory: true)
        try RecordingFiles.prepareRecordingsFolder(at: folder)
        XCTAssertEqual(try RedTeam.permissions(folder), 0o700)
        XCTAssertEqual(try RedTeam.permissions(movies), 0o755, "the parent is never changed")

        let shared = root.appendingPathComponent("Shared", isDirectory: true)
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shared.path)
        let linked = root.appendingPathComponent("Linked/CaptureOnly", isDirectory: true)
        try fm.createDirectory(at: linked.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linked, withDestinationURL: shared)
        XCTAssertThrowsError(try RecordingFiles.prepareRecordingsFolder(at: linked)) {
            XCTAssertTrue($0 is RecordingFiles.FolderIsLink)
        }
        XCTAssertEqual(try RedTeam.permissions(shared), 0o755, "the place the link points to is left alone")
        let leftover = shared.appendingPathComponent("Recording X.partial.mov")
        try Data("x".utf8).write(to: leftover)
        let emptyTemp = root.appendingPathComponent("tmp", isDirectory: true)
        try fm.createDirectory(at: emptyTemp, withIntermediateDirectories: true)
        RecordingFiles.cleanUpAtLaunch(folder: linked, temporaryFolder: emptyTemp, bin: RedTeam.bin(in: emptyTemp))
        XCTAssertTrue(fm.fileExists(atPath: leftover.path), "nothing goes away through a link")
    }

    /// The app's code never mentions its old name, except the clearly marked historical name
    /// used only to clean up export leftovers from old versions; and never the old folder.
    func testSourceCodeUsesTheNewNameOnly() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CaptureOnly", isDirectory: true)
        let files = (fm.enumerator(atPath: sources.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }
        XCTAssertGreaterThan(files.count, 5)
        var mentions: [String] = []
        for file in files {
            let lines = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "\n")
            for line in lines where line.lowercased().contains("screenstudiolite") || line.contains("Screen Studio Lite") {
                mentions.append("\(file): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(mentions, [
            "Files/RecordingFiles.swift: /// \"ScreenStudioLite\", so its leftovers carry that old name. This app never",
            "Files/RecordingFiles.swift: static let legacyAppName = \"ScreenStudioLite\"",
        ])
        let all = try files.map { try String(contentsOf: sources.appendingPathComponent($0), encoding: .utf8) }.joined()
        XCTAssertFalse(all.contains("Movies/ScreenStudioLite"), "the old recordings folder is never used")
    }

    /// The packaged app's name, bundle id, executable and entitlements.
    func testInfoPlistAndEntitlementsUseTheNewName() throws {
        let scripts = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts", isDirectory: true)
        let info = try XCTUnwrap(NSDictionary(contentsOf: scripts.appendingPathComponent("Info.plist")) as? [String: Any])
        XCTAssertEqual(info["CFBundleName"] as? String, Brand.name)
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, Brand.name)
        XCTAssertEqual(info["CFBundleExecutable"] as? String, "CaptureOnly")
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, "com.benvermeulen.CaptureOnly")
        for key in ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSScreenCaptureUsageDescription", "NSSpeechRecognitionUsageDescription"] {
            let text = try XCTUnwrap(info[key] as? String, key)
            XCTAssertTrue(text.hasPrefix(Brand.name + " "), key)
            XCTAssertTrue(text.contains("stays on this Mac."), key)
        }
        XCTAssertFalse(fm.fileExists(atPath: scripts.appendingPathComponent("ScreenStudioLite.entitlements").path))
        let entitlements = try XCTUnwrap(NSDictionary(contentsOf: scripts.appendingPathComponent("CaptureOnly.entitlements")) as? [String: Any])
        XCTAssertEqual(Set(entitlements.keys), Set(["com.apple.security.app-sandbox", "com.apple.security.assets.movies.read-write", "com.apple.security.device.camera", "com.apple.security.device.audio-input", "com.apple.security.files.user-selected.read-write"]))
        let script = try String(contentsOf: scripts.appendingPathComponent("make-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains(#"APP_NAME="CaptureOnly""#))
        let maker = try String(contentsOf: scripts.appendingPathComponent("make-certificate.sh"), encoding: .utf8)
        for one in [script, maker] { XCTAssertTrue(one.contains("\nCERTIFICATE=\"Clipo Signing\"\n"), "one makes it, and the other looks for it") }
        XCTAssertTrue(script.contains("--options runtime"), "hardened runtime")
        XCTAssertTrue(script.contains("WARNING: signing ad-hoc"), "the ad-hoc fallback still warns")
        XCTAssertFalse(script.contains("--deep") && !script.contains("No --deep"))
        let connect = try String(contentsOf: scripts.appendingPathComponent("connect-claude.sh"), encoding: .utf8)
        XCTAssertTrue(connect.contains("NAME=\"\(Brand.name)\"\n"), "the script calls the app by its name")
    }
}
