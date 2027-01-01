import AVFoundation
import XCTest
@testable import CaptureOnly

/// Part 3: path traversal and symbolic-link tricks. Expected: the app never reads or writes
/// outside the recording's folder, never writes through a link, and makes owner-only files in
/// the recordings folder.
///
/// Layout (all inside a private temporary folder):
///   <root>/recordings   stands in for ~/Movies/CaptureOnly (passed in, never the real one)
///   <root>/outside      a place the app must never touch
final class RedTeamPathTests: XCTestCase {
    private var root: URL!
    private var recordings: URL!
    private var outside: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = try RedTeam.makeTempFolder("paths")
        recordings = root.appendingPathComponent("recordings", isDirectory: true)
        outside = root.appendingPathComponent("outside", isDirectory: true)
        try RecordingFiles.prepareRecordingsFolder(at: recordings)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        XCTAssertFalse(RecordingFiles.isInside(recordings, folder: RedTeam.realRecordingsFolder))
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: root)
    }

    /// Every file under `folder` with its contents, to prove nothing changed there.
    private func snapshot(_ folder: URL) -> [String: Data] {
        var result: [String: Data] = [:]
        let items = fm.enumerator(atPath: folder.path)
        while let item = items?.nextObject() as? String {
            result[item] = fm.contents(atPath: folder.appendingPathComponent(item).path) ?? Data()
        }
        return result
    }

    // MARK: Odd names

    func testCompanionFilesStayNextToTheVideoForOddNames() throws {
        let long = String(repeating: "a", count: 240)
        let names = ["..", "...mov", ".mov", "..\u{2215}..\u{2215}etc.mov", "a\nb\rc.mov", "名前 🎬.mov",
                     "\u{202E}vom.exe.mov", "con.mov", "%2e%2e%2fsecret.mov", " .mov", long + ".mov", "noextension"]
        for name in names {
            let video = recordings.appendingPathComponent(name)
            // Companions sit next to the file the path really names (for "..", that is the
            // folder above, never two levels up).
            let home = video.standardizedFileURL.deletingLastPathComponent().standardizedFileURL.path
            let companions = RecordingOutputs.expectedFiles(forVideo: video).dropFirst()
                + [RecordingFiles.partialURL(for: video), RecordingFiles.partialURL(for: WebcamTrackInfo.videoURL(forVideo: video)),
                   RecordingFiles.partialURL(for: MicTrackInfo.audioURL(forVideo: video))]
            for url in companions {
                XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, home, "\(name) → \(url.path)")
                if name != ".." {
                    XCTAssertEqual(home, recordings.standardizedFileURL.path, name)
                }
                XCTAssertFalse(url.lastPathComponent.contains("/"), name)
            }
        }
    }

    func testTraversalInPathsIsNotInsideTheRecordingsFolder() {
        let tricks = ["../outside/x.mov", "sub/../../outside/x.mov", "./../recordings2/x.mov", "/../../etc/passwd"]
        for trick in tricks {
            let url = URL(fileURLWithPath: recordings.path + "/" + trick)
            XCTAssertFalse(RecordingFiles.isInside(url, folder: recordings), trick)
        }
        XCTAssertTrue(RecordingFiles.isInside(URL(fileURLWithPath: recordings.path + "/sub/../x.mov"), folder: recordings))
        XCTAssertFalse(RecordingFiles.isInside(URL(fileURLWithPath: "/etc/passwd"), folder: recordings))
    }

    func testTooLongNamesFailCleanly() throws {
        let video = recordings.appendingPathComponent(String(repeating: "b", count: 250) + ".mov")
        XCTAssertThrowsError(try WebcamTrackInfo(offset: 0, bubble: WebcamBubbleSettings())
            .write(to: WebcamTrackInfo.url(forVideo: video))) {
            XCTAssertFalse($0.localizedDescription.isEmpty)
        }
        XCTAssertThrowsError(try WebcamTrackInfo.load(from: WebcamTrackInfo.url(forVideo: video)))
        XCTAssertThrowsError(try CursorLog.load(from: CursorLog.url(forVideo: video)))
    }

    func testUnicodeAndNewlineNamesWriteOnlyInsideTheirFolder() throws {
        let outsideBefore = snapshot(outside)
        let rootBefore = Set(try fm.contentsOfDirectory(atPath: root.path))
        for name in ["Démo\n2 🎬.mov", "\u{202E}vom.mov", "..mov"] {
            let video = recordings.appendingPathComponent(name)
            try emptyCursorLog().write(to: CursorLog.url(forVideo: video))
            try WebcamTrackInfo(offset: 0.1, bubble: WebcamBubbleSettings()).write(to: WebcamTrackInfo.url(forVideo: video))
            for url in [CursorLog.url(forVideo: video), WebcamTrackInfo.url(forVideo: video)] {
                XCTAssertTrue(fm.fileExists(atPath: url.path), url.lastPathComponent)
                XCTAssertEqual(try RedTeam.permissions(url), 0o600, "owner-only in the recordings folder")
            }
        }
        XCTAssertEqual(snapshot(outside), outsideBefore)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: root.path)), rootBefore)
    }

    private func emptyCursorLog() -> CursorLog {
        CursorLog(recordedAt: Date(), source: "t", display: .init(id: 1, width: 1, height: 1, scale: 1),
                  video: .init(width: 1, height: 1), samples: [], clicks: [])
    }

    // MARK: Symbolic links to companion files

    func testSymlinkedCompanionsPointingOutsideAreNeitherReadNorWritten() throws {
        let video = recordings.appendingPathComponent("Recording.mov")
        // Real, valid files outside, which must neither be read nor changed through a link.
        let secretCursor = outside.appendingPathComponent("secret.cursor.json")
        try CursorLog(recordedAt: Date(), source: "test", display: .init(id: 1, width: 100, height: 100, scale: 1),
                      video: .init(width: 320, height: 200), samples: [.init(t: 0, x: 1, y: 1)], clicks: [])
            .write(to: secretCursor)
        let secretTiming = outside.appendingPathComponent("secret.webcam.json")
        try WebcamTrackInfo(offset: 0).write(to: secretTiming)
        for (link, target) in [(CursorLog.url(forVideo: video), secretCursor), (WebcamTrackInfo.url(forVideo: video), secretTiming)] {
            try fm.createSymbolicLink(at: link, withDestinationURL: target)
        }
        let outsideBefore = snapshot(outside)

        // Reading through a link is refused.
        XCTAssertThrowsError(try CursorLog.load(from: CursorLog.url(forVideo: video))) { XCTAssertTrue($0 is JSONFileLimit.NotAFile) }
        XCTAssertThrowsError(try WebcamTrackInfo.load(from: WebcamTrackInfo.url(forVideo: video))) { XCTAssertTrue($0 is JSONFileLimit.NotAFile) }
        // Writing through a link is refused; the files outside stay exactly as they were.
        XCTAssertThrowsError(try emptyCursorLog().write(to: CursorLog.url(forVideo: video))) {
            XCTAssertTrue($0 is RecordingFiles.LinkRefused)
        }
        XCTAssertThrowsError(try WebcamTrackInfo(offset: 1, bubble: WebcamBubbleSettings())
            .write(to: WebcamTrackInfo.url(forVideo: video))) {
            XCTAssertTrue($0 is RecordingFiles.LinkRefused)
        }
        XCTAssertEqual(snapshot(outside), outsideBefore)
        XCTAssertTrue(RecordingFiles.isSymbolicLink(CursorLog.url(forVideo: video)))
    }

    // MARK: Symbolic-link recordings folder

    func testSymlinkedRecordingsFolderIsRefusedAndLeftAlone() throws {
        let shared = outside.appendingPathComponent("Shared", isDirectory: true)
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shared.path)
        let leftover = shared.appendingPathComponent("Someone else.partial.mov")
        try Data("keep".utf8).write(to: leftover)
        let link = root.appendingPathComponent("LinkedRecordings")
        try fm.createSymbolicLink(at: link, withDestinationURL: shared)

        XCTAssertThrowsError(try RecordingFiles.prepareRecordingsFolder(at: link)) { error in
            XCTAssertTrue(error is RecordingFiles.FolderIsLink)
            XCTAssertTrue(error.localizedDescription.contains("link"))
        }
        let emptyTemp = root.appendingPathComponent("tmp", isDirectory: true)
        try fm.createDirectory(at: emptyTemp, withIntermediateDirectories: true)
        RecordingFiles.cleanUpAtLaunch(folder: link, temporaryFolder: emptyTemp, bin: RedTeam.bin(in: emptyTemp))
        XCTAssertTrue(fm.fileExists(atPath: leftover.path), "nothing goes away through a linked folder")
        XCTAssertEqual(try RedTeam.permissions(shared), 0o755, "the linked folder's permissions are not changed")

        // A normal folder is still tidied and made owner-only.
        let partial = recordings.appendingPathComponent("Old.partial.mov")
        try Data("x".utf8).write(to: partial)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: recordings.path)
        RecordingFiles.cleanUpAtLaunch(folder: recordings, temporaryFolder: emptyTemp, bin: RedTeam.bin(in: emptyTemp))
        XCTAssertFalse(fm.fileExists(atPath: partial.path))
        XCTAssertEqual(try RedTeam.permissions(recordings), 0o700)
    }

    func testOwnerOnlyFilesInTheRecordingsFolder() throws {
        let video = recordings.appendingPathComponent("Recording.mov")
        try emptyCursorLog().write(to: CursorLog.url(forVideo: video))
        try WebcamTrackInfo(offset: 0, bubble: WebcamBubbleSettings()).write(to: WebcamTrackInfo.url(forVideo: video))
        for url in [CursorLog.url(forVideo: video), WebcamTrackInfo.url(forVideo: video)] {
            XCTAssertEqual(try RedTeam.permissions(url), 0o600, url.lastPathComponent)
        }
        XCTAssertEqual(try RedTeam.permissions(recordings), 0o700)
    }
}
