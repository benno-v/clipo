import AVFoundation
import Darwin
import XCTest
@testable import CaptureOnly

/// Part 5: do the recorded files give away who made them or where? Writes a made-up screen
/// video and webcam video with the app's real writers (and the two JSON sidecars), then inspects
/// them with AVFoundation, a raw byte scan, ffprobe (only if it is already installed) and mdls,
/// and checks their extended attributes.
final class RedTeamMetadataTests: XCTestCase {
    private var folder: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        folder = try RedTeam.makeTempFolder("metadata")
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: folder)
    }

    /// Words that must never appear inside a recorded file.
    private func identifyingStrings(source: URL) -> [String] {
        var words = [NSUserName(), NSFullUserName(), "/Users/", fm.temporaryDirectory.path, folder.path, source.path, source.lastPathComponent,
                     source.deletingPathExtension().lastPathComponent, fm.homeDirectoryForCurrentUser.path]
        if let host = Host.current().localizedName { words.append(host) }
        words.append(ProcessInfo.processInfo.hostName.components(separatedBy: ".").first ?? "")
        return words.filter { $0.count >= 4 && $0 != "/private" }
    }

    private func run(_ tool: String, _ arguments: [String]) -> String? {
        guard fm.isExecutableFile(atPath: tool) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    /// Printable runs of 5+ characters in the file (like `strings`).
    private func printableStrings(_ data: Data) -> [String] {
        var result: [String] = []
        var current: [UInt8] = []
        for byte in data {
            if (0x20...0x7E).contains(byte) { current.append(byte); continue }
            if current.count >= 5 { result.append(String(decoding: current, as: UTF8.self)) }
            current.removeAll(keepingCapacity: true)
        }
        if current.count >= 5 { result.append(String(decoding: current, as: UTF8.self)) }
        return result
    }

    func testRecordedFilesCarryNoIdentifyingMetadata() async throws {
        // The file names include the user name, so a leak of the path would show.
        let screen = folder.appendingPathComponent("Recording by \(NSUserName()) secret-source.mov")
        let screenWriter = try RecordingWriter(url: screen, width: 320, height: 200)
        let webcamURL = WebcamTrackInfo.videoURL(forVideo: screen)
        // The webcam file with the microphone's sound in it (milestone 13).
        let webcamWriter = WebcamWriter(url: webcamURL, audioPlan: WebcamAudioPlan(sampleRate: 48_000, channels: 1))
        for i in 0..<8 {
            let host = CMTime(value: CMTimeValue(9000 + i), timescale: 30)
            screenWriter.append(try RedTeam.sampleBuffer(pts: host, width: 320, height: 200) { _ in 60 })
            webcamWriter.append(try RedTeam.sampleBuffer(pts: host, width: 160, height: 120) { _ in 200 }, hostTime: host)
            webcamWriter.appendSound(try RedTeam.audioBuffer(pts: host, frames: 1600), hostTime: host)
            try await Task.sleep(for: .milliseconds(3))
        }
        _ = try await screenWriter.finish()
        let webcam = try await webcamWriter.finish()
        XCTAssertNotNil(webcam.audio, "the scanned webcam file really has sound in it")
        try await inspect(screen, source: screen)
        try await inspect(webcamURL, source: screen)

        // The JSON sidecars hold timing and layout only: no user name, computer name or path.
        let info = WebcamTrackInfo.url(forVideo: screen)
        try WebcamTrackInfo(offset: 0.1, bubble: WebcamBubbleSettings(), audio: WebcamAudioInfo(track: webcam.audio))
            .write(to: info)
        let cursor = CursorLog.url(forVideo: screen)
        try CursorLog(recordedAt: Date(), source: "appKitMonitor", display: .init(id: 1, width: 1440, height: 900, scale: 2),
                      video: .init(width: 320, height: 200), samples: [.init(t: 0, x: 1, y: 1)], clicks: [])
            .write(to: cursor)
        for url in [info, cursor] {
            let text = try String(contentsOf: url, encoding: .utf8).lowercased()
            for word in identifyingStrings(source: screen) {
                XCTAssertFalse(text.contains(word.lowercased()), "\(url.lastPathComponent) contains \"\(word)\"")
            }
        }
    }

    /// The microphone file and its timing file give nothing away either (no user, computer,
    /// path or device name).
    func testMicFilesCarryNoIdentifyingMetadata() async throws {
        let screen = folder.appendingPathComponent("Recording by \(NSUserName()) secret-source.mov")
        let micURL = MicTrackInfo.audioURL(forVideo: screen)
        let writer = MicWriter(url: micURL)
        for i in 0..<6 {
            let pts = CMTime(value: CMTimeValue(48_000 * 50 + i * 4800), timescale: 48_000)
            writer.append(try RedTeam.audioBuffer(pts: pts, frames: 4800), hostTime: pts)
            try await Task.sleep(for: .milliseconds(3))
        }
        _ = try await writer.finish()
        try await inspect(micURL, source: screen)
        let info = MicTrackInfo.url(forVideo: screen)
        try MicTrackInfo(offset: 0.02, sampleRate: 48_000, channels: 1).write(to: info)
        let text = try String(contentsOf: info, encoding: .utf8).lowercased()
        for word in identifyingStrings(source: screen) + ["microphone\" :", "airpods", "rode"] {
            XCTAssertFalse(text.contains(word.lowercased()), "\(info.lastPathComponent) contains \"\(word)\"")
        }
    }

    private func inspect(_ output: URL, source: URL) async throws {
        let data = try Data(contentsOf: output)
        let words = identifyingStrings(source: source)
        var report: [String] = ["file: \(output.lastPathComponent), \(data.count) bytes"]

        // 1. Raw bytes (UTF-8 and UTF-16), case-insensitive.
        let lowerText = String(decoding: data, as: UTF8.self).lowercased()
        let utf16 = String(decoding: data.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }, as: UTF16.self).lowercased()
        for word in words {
            XCTAssertFalse(lowerText.contains(word.lowercased()), "byte scan found \"\(word)\" in \(output.lastPathComponent)")
            XCTAssertFalse(utf16.contains(word.lowercased()), "UTF-16 scan found \"\(word)\"")
        }
        let strings = printableStrings(data).filter { $0.rangeOfCharacter(from: .letters) != nil }
        report.append("printable strings: \(Array(Set(strings)).sorted().prefix(40))")

        // 2. AVFoundation metadata (file and tracks).
        let asset = AVURLAsset(url: output)
        let metadata = try await asset.load(.metadata)
        report.append("file metadata items: \(metadata.count)")
        for item in metadata {
            let value = try await item.load(.stringValue) ?? "(non-text)"
            report.append("  \(item.identifier?.rawValue ?? "?") = \(value)")
            for word in words { XCTAssertFalse(value.lowercased().contains(word.lowercased()), "metadata \(item) leaks \(word)") }
        }
        let common = try await asset.load(.commonMetadata)
        XCTAssertTrue(common.allSatisfy { $0.commonKey != .commonKeyLocation }, "no location in the file")
        for track in try await asset.load(.tracks) {
            let items = try await track.load(.metadata)
            report.append("track \(track.trackID) \(track.mediaType.rawValue): \(items.count) metadata items")
        }
        if let date = try await asset.load(.creationDate) {
            report.append("creation date: \(try await date.load(.dateValue).map { "\($0)" } ?? "?")")
        }

        // 3. ffprobe, only if already installed (nothing is installed by this test).
        let ffprobe = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe"].first { fm.isExecutableFile(atPath: $0) }
        if let ffprobe, let json = run(ffprobe, ["-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", output.path]) {
            for word in words where !output.path.lowercased().contains(word.lowercased()) {
                XCTAssertFalse(json.lowercased().contains(word.lowercased()), "ffprobe shows \"\(word)\"")
            }
            let tagLines = json.components(separatedBy: "\n").filter {
                $0.contains("\"tags\"") || $0.contains("handler_name") || $0.contains("encoder") || $0.contains("creation_time")
                    || $0.contains("major_brand") || $0.contains("compatible_brands") || $0.contains("vendor_id") || $0.contains("location")
                    || $0.contains("comment")
            }
            report.append("ffprobe: " + tagLines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " "))
        } else {
            report.append("ffprobe: not installed")
        }

        // 4. mdls (Spotlight's view of the file; it lists the path itself, so only the content keys are checked).
        if let mdls = run("/usr/bin/mdls", [output.path]) {
            let contentLines = mdls.components(separatedBy: "\n").filter {
                !$0.contains("kMDItemPath") && !$0.contains("kMDItemFSName") && !$0.contains("kMDItemDisplayName")
            }
            for word in words where word != output.lastPathComponent {
                let hits = contentLines.filter { $0.lowercased().contains(word.lowercased()) }
                XCTAssertTrue(hits.isEmpty, "mdls shows \(word): \(hits)")
            }
            report.append("mdls: " + mdls.components(separatedBy: "\n").filter {
                $0.contains("Creator") || $0.contains("Author") || $0.contains("WhereFroms") || $0.contains("Encoding")
                    || $0.contains("Codecs") || $0.contains("kMDItemContentCreationDate ")
            }.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " | "))
        }

        // 5. Extended attributes: no quarantine or "where from" tags.
        let size = listxattr(output.path, nil, 0, 0)
        var names: [String] = []
        if size > 0 {
            var buffer = [CChar](repeating: 0, count: size)
            listxattr(output.path, &buffer, size, 0)
            names = buffer.split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
        }
        report.append("extended attributes: \(names)")
        XCTAssertFalse(names.contains { $0.contains("WhereFroms") || $0.contains("quarantine") }, "\(names)")

        print("METADATA REPORT\n" + report.joined(separator: "\n"))
    }
}
