import AVFoundation
import XCTest
@testable import CaptureOnly

/// Recording only records: a recording is a set of separate files, the screen video is never
/// merged with anything while recording, and older sidecar files are never touched. (The one thing
/// in one file: the webcam picture and the microphone sound.) The Directing room makes a new file
/// afterwards, and that code lives in one folder. All files are made up, in a private temporary folder.
final class RecordOnlyTests: XCTestCase {
    private var folder: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("record-only")
        XCTAssertFalse(RecordingFiles.isInside(folder, folder: RedTeam.realRecordingsFolder))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: folder)
    }

    // MARK: Files per recording

    func testARecordingIsSixSeparateFilesAndNoMP4() {
        let video = folder.appendingPathComponent("Recording 2026-12-16 at 10.00.00.mov")
        let names = RecordingOutputs.expectedFiles(forVideo: video).map(\.lastPathComponent)
        XCTAssertEqual(names, ["Recording 2026-12-16 at 10.00.00.mov", "Recording 2026-12-16 at 10.00.00.cursor.json",
                               "Recording 2026-12-16 at 10.00.00.webcam.mov", "Recording 2026-12-16 at 10.00.00.webcam.json",
                               "Recording 2026-12-16 at 10.00.00.mic.m4a", "Recording 2026-12-16 at 10.00.00.mic.json"])
        XCTAssertEqual(Set(names).count, 6, "every file has its own name")
        XCTAssertFalse(names.contains { $0.lowercased().hasSuffix(".mp4") }, "no combined MP4")

        var outputs = RecordingOutputs(screen: video)
        XCTAssertEqual(outputs.allFiles, [video], "webcam and microphone off and no cursor log: just the screen video")
        outputs.cursorLog = CursorLog.url(forVideo: video)
        outputs.webcamVideo = WebcamTrackInfo.videoURL(forVideo: video)
        outputs.webcamInfo = WebcamTrackInfo.url(forVideo: video)
        outputs.micAudio = MicTrackInfo.audioURL(forVideo: video)
        outputs.micInfo = MicTrackInfo.url(forVideo: video)
        XCTAssertEqual(outputs.allFiles.map(\.lastPathComponent), names)
        XCTAssertTrue(outputs.allFiles.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL })
    }

    // MARK: Exporting only in the Directing room, and no network code anywhere

    private var sourcesFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CaptureOnly", isDirectory: true)
    }

    private func sourceFiles() -> [String] {
        (fm.enumerator(atPath: sourcesFolder.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }.sorted()
    }

    /// The file's code lines, without whole-line comments.
    private func codeLines(_ file: String) throws -> [String] {
        try String(contentsOf: sourcesFolder.appendingPathComponent(file), encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
    }

    /// Reads the app's source code and checks that exporting, merging and compositing code is only
    /// in Directing/, that there is no network code at all, and that no system sound is recorded.
    func testExportCodeOnlyInDirectingAndNoNetworkCode() throws {
        let files = sourceFiles()
        XCTAssertGreaterThan(files.count, 5, "found the source folder")
        // Exporting / merging / compositing / playing.
        let onlyWhenDirecting = [
            "AVAssetExportSession", "AVMutableComposition", "AVVideoComposition", "AVMutableVideoComposition", "AVAssetReader",
            "CIContext", ".mp4\"", "FrameRenderer", "AVPlayer", "AVMutableAudioMix", "AVAssetImageGenerator",
        ]
        let forbidden = [
            // Code from before the app was renamed.
            "MovieExporter", "ExportSettings", "ExportJob", "WebcamRenderer", "EditorProject", "ProjectFile", "NSSavePanel",
            // System sound / other recorders.
            "capturesAudio = true", "AVAudioRecorder", "AVAudioEngine", "SCStreamOutputType.audio", "type: .audio",
            // Network. The only web addresses are in one file, and macOS opens them after you press a button.
            "URLSession", "NWConnection", "CFSocket", "WKWebView", "http://", "https://", "import Network",
        ]
        var hits: [String] = []
        for file in files {
            let code = try codeLines(file)
            // The player's surface is the one piece of it in UI/. Clean-up knows the partial name, and
            // a project knows what a finished video is called.
            let directing = file.hasPrefix("Directing/") || file == "UI/DirectingDesk.swift" || file == "Files/RecordingFiles.swift"
            let allowed = directing ? onlyWhenDirecting : file == "Files/Project.swift" ? [".mp4\""] : file == "App/Links.swift" ? ["https://", "http://"] : []
            for word in forbidden + onlyWhenDirecting where !allowed.contains(word) && code.contains(where: { $0.contains(word) }) {
                hits.append("\(file): \(word)")
            }
        }
        XCTAssertEqual(hits, [])
    }

    /// The one program that the app can start is one named script, and only one file knows about it.
    func testOnlyTheConnectorCanRunAScript() throws {
        let runners = try sourceFiles().filter { file in
            let code = try codeLines(file).joined(separator: "\n")
            return ["NSUserUnixTask", "NSUserScriptTask", "NSUserAppleScriptTask", "Process()", "posix_spawn", "NSAppleScript"].contains { code.contains($0) }
        }
        XCTAssertEqual(runners, ["Directing/ClaudeConnector.swift"])
        let code = try codeLines("Directing/ClaudeConnector.swift").joined(separator: "\n")
        XCTAssertFalse(code.contains("Process()"))
        // The copy for other people is built without it (scripts/make-app.sh checks the finished app for the same word).
        let parts = code.components(separatedBy: "\n#")
        XCTAssertEqual(parts.map { $0.components(separatedBy: "\n")[0] }.dropFirst(), ["if FOR_SHARING", "else", "endif"])
        XCTAssertEqual(parts.map { $0.contains("NSUserUnixTask") }, [false, false, true, false])
    }

    /// What you copied somewhere else is yours. One line can read it, and that is for the button Paste the answer.
    /// What the app copies stays on this Mac, and out of the lists that some apps keep of it.
    func testOnlyOnePlaceReadsTheClipboard() throws {
        let readers = try sourceFiles().filter { file in
            let code = try codeLines(file).joined(separator: "\n")
            return ["string(forType:", "data(forType:", "readObjects(", "pasteboardItems", "PasteButton("].contains { code.contains($0) }
        }
        XCTAssertEqual(readers, ["App/MacFiles.swift"])
        let code = try codeLines("App/MacFiles.swift").joined(separator: "\n")
        XCTAssertTrue(code.contains("prepareForNewContents(with: .currentHostOnly)") && code.contains("org.nspasteboard.ConcealedType"))
    }

    /// Sound code (audio APIs) appears only in the microphone capture and permission, the
    /// microphone writer and the webcam writer; never in the screen writer or screen capture.
    func testSoundCodeOnlyInTheMicAndWebcamWritersAndCapture() throws {
        let files = sourceFiles()
        let allowed: Set<String> = ["Capture/MicrophoneCapture.swift", "Capture/MicrophonePermission.swift",
                                    "Files/MicWriter.swift", "Files/WebcamWriter.swift",
                                    "Directing/Transcriber.swift", "Directing/CutAssembler.swift"]
        let soundAPIs = ["AVCaptureAudio", "AVMediaType.audio", "mediaType: .audio", "for: .audio", "(.audio)",
                         "kAudioFormat", "kAudioChannelLayout", "AudioStreamBasicDescription", "AVAudio",
                         "AVFormatIDKey", "AVSampleRateKey", "AVNumberOfChannelsKey", "CMAudio", "AudioChannelLayout"]
        var hits: [String] = []
        for file in files where !allowed.contains(file) {
            let code = try codeLines(file)
            for word in soundAPIs where code.contains(where: { $0.contains(word) }) {
                hits.append("\(file): \(word)")
            }
        }
        XCTAssertEqual(hits, [], "sound code outside the microphone and webcam writers / microphone capture")
        for file in allowed { XCTAssertTrue(files.contains(file), "\(file) exists") }

        // The screen writer and the screen capture never touch sound or the microphone; the
        // screen capture's only sound word is the line that switches system sound off.
        for screenFile in ["Files/RecordingWriter.swift", "Capture/ScreenCaptureEngine.swift"] {
            let code = try codeLines(screenFile)
            let soundy = code.filter {
                let l = $0.lowercased()
                return l.contains("audio") || l.contains("sound") || $0.contains("Mic") || $0.contains("Webcam")
            }.map { $0.trimmingCharacters(in: .whitespaces) }
            XCTAssertEqual(soundy, screenFile.hasSuffix("ScreenCaptureEngine.swift") ? ["config.capturesAudio = false"] : [],
                           "\(screenFile) must not touch sound, the microphone or the webcam")
        }
        // The webcam capture only handles the picture (the microphone feeds the writer itself).
        let webcamCapture = try codeLines("Capture/WebcamCapture.swift").joined(separator: "\n")
        XCTAssertFalse(webcamCapture.lowercased().contains("audio") || webcamCapture.contains("Mic"))
    }

    /// Exactly three writers, each writing its own file: the screen (one video track, .mov), the
    /// webcam (video + optional microphone sound, .mov), the separate microphone file (sound
    /// only, .m4a). Only the webcam and microphone writers can receive sound, and nothing can
    /// write the screen into the webcam file or the webcam into the screen file.
    func testNoCombinedScreenAndWebcamFileCanBeWritten() throws {
        let files = sourceFiles()
        let writers = try files.filter { try codeLines($0).joined().contains("AVAssetWriter(") }
        XCTAssertEqual(Set(writers), ["Files/RecordingWriter.swift", "Files/WebcamWriter.swift", "Files/MicWriter.swift"])

        let screen = try codeLines("Files/RecordingWriter.swift").joined(separator: "\n")
        XCTAssertEqual(screen.components(separatedBy: "writer.add(").count - 1, 1, "exactly one track in the screen file")
        XCTAssertTrue(screen.contains("mediaType: .video"))
        XCTAssertTrue(screen.contains("fileType: .mov"))

        let webcam = try codeLines("Files/WebcamWriter.swift").joined(separator: "\n")
        XCTAssertEqual(webcam.components(separatedBy: "writer.add(").count - 1, 2, "webcam picture + microphone sound, nothing else")
        XCTAssertTrue(webcam.contains("fileType: .mov"))
        XCTAssertFalse(webcam.contains("RecordingWriter") || webcam.contains("ScreenCapture"), "the screen never goes into the webcam file")

        let mic = try codeLines("Files/MicWriter.swift").joined(separator: "\n")
        XCTAssertTrue(mic.contains("mediaType: .audio"))
        XCTAssertTrue(mic.contains("fileType: .m4a"))
        XCTAssertFalse(mic.contains("mediaType: .video") || mic.contains("AVVideo"), "the mic file has no video")
        XCTAssertEqual(mic.components(separatedBy: "writer.add(").count - 1, 1, "exactly one track in the mic file")

        // Only the webcam and microphone writers can be handed sound (the types that adopt
        // `MicSoundSink`).
        let sinks = try files.flatMap { file in
            try codeLines(file).filter { ($0.contains("class ") || $0.contains("struct ") || $0.contains("extension "))
                && $0.contains("MicSoundSink") && !$0.contains("protocol ") }.map { _ in file }
        }
        XCTAssertEqual(Set(sinks), ["Files/WebcamWriter.swift", "Files/MicWriter.swift"])
        // The screen capture only ever writes with the screen writer, and the webcam writer never
        // sees screen frames.
        let engine = try codeLines("Capture/ScreenCaptureEngine.swift").joined(separator: "\n")
        XCTAssertTrue(engine.contains("RecordingWriter"))
        XCTAssertFalse(engine.contains("WebcamWriter") || engine.contains("MicWriter") || engine.contains("MicSound"))
    }

    /// The real writers, fed made-up frames and sound into one folder: the screen file stays a
    /// silent single video track; the webcam file has its picture plus the microphone sound;
    /// nothing else is made (no combined file, no MP4, no separate mic file, no leftovers).
    func testScreenStaysSilentAndSeparateWhileWebcamHasTheSound() async throws {
        let screen = folder.appendingPathComponent("Recording M.mov")
        let screenWriter = try RecordingWriter(url: screen, width: 160, height: 100)
        let webcamWriter = WebcamWriter(url: WebcamTrackInfo.videoURL(forVideo: screen),
                                        audioPlan: WebcamAudioPlan(sampleRate: 48_000, channels: 1))
        let router = MicSoundRouter(webcam: webcamWriter, fallbackURL: MicTrackInfo.audioURL(forVideo: screen))
        for i in 0..<30 {
            let t = CMTime(seconds: 200 + Double(i) / 30, preferredTimescale: 48_000)
            screenWriter.append(try RedTeam.sampleBuffer(pts: t, width: 160, height: 100))
            webcamWriter.append(try RedTeam.sampleBuffer(pts: t, width: 160, height: 120), hostTime: t)
            router.route(try RedTeam.audioBuffer(pts: t, frames: 1600), hostTime: t)
            try await Task.sleep(for: .milliseconds(3))
        }
        let sound = await router.finish()
        XCTAssertNil(sound.separateFile, "with the webcam on there is no separate microphone file")
        XCTAssertTrue(sound.routedIntoWebcam)
        _ = try await screenWriter.finish()
        let webcam = try await webcamWriter.finish()
        XCTAssertNotNil(webcam.audio)
        for (url, wantVideo, wantAudio) in [(screen, 1, 0), (webcam.url, 1, 1)] {
            let asset = AVURLAsset(url: url)
            let video = try await asset.loadTracks(withMediaType: .video).count
            let audio = try await asset.loadTracks(withMediaType: .audio).count
            let all = try await asset.load(.tracks).count
            XCTAssertEqual(video, wantVideo, url.lastPathComponent)
            XCTAssertEqual(audio, wantAudio, url.lastPathComponent)
            XCTAssertEqual(all, wantVideo + wantAudio, "\(url.lastPathComponent): nothing else merged in")
            XCTAssertEqual(try RedTeam.permissions(url), 0o600, url.lastPathComponent)
        }
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: folder.path)),
                       ["Recording M.mov", "Recording M.webcam.mov"], "no combined file, no mic file, no leftovers")
    }

    // MARK: Nothing is drawn into, flipped or merged into the videos

    /// The webcam file is the camera's picture as it came: not mirrored, no bubble, no screen.
    func testWebcamFileIsNotMirroredOrDecorated() async throws {
        let url = folder.appendingPathComponent("Recording.webcam.mov")
        let writer = WebcamWriter(url: url)
        // Left half white, right half black.
        for i in 0..<10 {
            let host = CMTime(seconds: 100 + Double(i) / 30, preferredTimescale: 90_000)
            writer.append(try RedTeam.sampleBuffer(pts: host, width: 160, height: 120) { $0 < 80 ? 255 : 0 }, hostTime: host)
            try await Task.sleep(for: .milliseconds(3))
        }
        let finished = try await writer.finish()
        let asset = AVURLAsset(url: finished.url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 0, "no sound is recorded")
        let size = try await XCTUnwrap(videoTracks.first).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 160, height: 120), "the full camera picture, not cut to a bubble")
        let left = try await RedTeam.brightness(of: url, at: (20, 60))
        let right = try await RedTeam.brightness(of: url, at: (140, 60))
        let corner = try await RedTeam.brightness(of: url, at: (2, 2))
        XCTAssertFalse(left.isEmpty)
        XCTAssertTrue(left.allSatisfy { $0 > 200 }, "left stays left (not mirrored): \(left)")
        XCTAssertTrue(right.allSatisfy { $0 < 50 }, "right stays right: \(right)")
        XCTAssertTrue(corner.allSatisfy { $0 > 200 }, "no bubble mask or border in the corner: \(corner)")
    }

    /// The screen video has only the screen: one video track, no sound, no webcam bubble.
    func testScreenFileHasNoWebcamOrSound() async throws {
        let url = folder.appendingPathComponent("Recording.mov")
        let writer = try RecordingWriter(url: url, width: 320, height: 200)
        for i in 0..<10 {
            writer.append(try RedTeam.sampleBuffer(pts: CMTime(value: CMTimeValue(3000 + i), timescale: 30),
                                                   width: 320, height: 200) { _ in 40 })
            try await Task.sleep(for: .milliseconds(3))
        }
        _ = try await writer.finish()
        let asset = AVURLAsset(url: url)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        let allTracks = try await asset.load(.tracks)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 0)
        XCTAssertEqual(allTracks.count, 1, "nothing else is merged in")
        // Where a default bubble would go (bottom right), the screen is untouched.
        let rect = WebcamLayout.rect(settings: WebcamBubbleSettings(), frame: CGRect(x: 0, y: 0, width: 320, height: 200),
                                     cameraAspect: 16.0 / 9.0)
        let values = try await RedTeam.brightness(of: url, at: (Int(rect.midX), Int(rect.midY)))
        XCTAssertFalse(values.isEmpty)
        XCTAssertTrue(values.allSatisfy { abs($0 - 40) < 15 }, "\(values)")
    }

    /// The webcam writer gets frames stamped on the host clock (like the camera gives them);
    /// the file must start at 0 and remember the host time of its first frame.
    func testWebcamWriterStartsAtZeroAndRemembersFirstFrameTime() async throws {
        let url = folder.appendingPathComponent("rec.webcam.mov")
        let writer = WebcamWriter(url: url)
        for i in 0..<15 {
            let host = CMTime(seconds: 5000 + Double(i) / 30, preferredTimescale: 90_000)
            writer.append(try RedTeam.sampleBuffer(pts: host, width: 160, height: 120), hostTime: host)
            // As fast as a real camera. Much faster, and a Mac that is busy leaves some out.
            try await Task.sleep(for: .milliseconds(33))
        }
        // While recording it is written under a temporary ".partial.mov" name.
        XCTAssertTrue(fm.fileExists(atPath: writer.partialURL.path))
        XCTAssertFalse(fm.fileExists(atPath: url.path))
        let finished = try await writer.finish()
        XCTAssertEqual(finished.startHostTime, 5000, accuracy: 0.001)
        // Finished: renamed to the final name, owner-only, no partial left.
        XCTAssertEqual(finished.url, url)
        XCTAssertFalse(fm.fileExists(atPath: writer.partialURL.path))
        XCTAssertEqual(try RedTeam.permissions(url), 0o600)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(duration, 0.5, accuracy: 0.05)
    }

    // MARK: Older .ssproject.json files are kept as they are

    func testExistingProjectFilesAreNeverDeletedOrRewritten() throws {
        let recordings = folder.appendingPathComponent("recordings", isDirectory: true)
        try RecordingFiles.prepareRecordingsFolder(at: recordings)
        let video = recordings.appendingPathComponent("Recording Old.mov")
        try Data("video".utf8).write(to: video)
        let project = recordings.appendingPathComponent("Recording Old.ssproject.json")
        let projectData = Data(#"{"version":4,"zoomSegments":[{"start":1,"end":2}],"callouts":[]}"#.utf8)
        try projectData.write(to: project)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: project.path)
        let before = try fm.attributesOfItem(atPath: project.path)[.modificationDate] as? Date

        // Launch clean-up and writing every sidecar of that recording.
        let emptyTemp = folder.appendingPathComponent("tmp", isDirectory: true)
        try fm.createDirectory(at: emptyTemp, withIntermediateDirectories: true)
        RecordingFiles.cleanUpAtLaunch(folder: recordings, temporaryFolder: emptyTemp, bin: RedTeam.bin(in: emptyTemp))
        try CursorLog(recordedAt: Date(), source: "appKitMonitor", display: .init(id: 1, width: 1, height: 1, scale: 1),
                      video: .init(width: 1, height: 1), samples: [], clicks: [])
            .write(to: CursorLog.url(forVideo: video))
        try WebcamTrackInfo(offset: 0.1, bubble: WebcamBubbleSettings())
            .write(to: WebcamTrackInfo.url(forVideo: video))
        try MicTrackInfo(offset: 0.05, sampleRate: 48_000, channels: 1)
            .write(to: MicTrackInfo.url(forVideo: video))

        XCTAssertEqual(fm.contents(atPath: project.path), projectData)
        XCTAssertEqual(try RedTeam.permissions(project), 0o644, "not even its permissions are changed")
        XCTAssertEqual(try fm.attributesOfItem(atPath: project.path)[.modificationDate] as? Date, before)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: recordings.path)),
                       ["Recording Old.mov", "Recording Old.ssproject.json", "Recording Old.cursor.json", "Recording Old.webcam.json",
                        "Recording Old.mic.json"])
    }
}
