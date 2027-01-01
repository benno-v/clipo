import XCTest
@testable import CaptureOnly

/// Owner-only files, partial-file clean-up (including export leftovers from older versions) and
/// JSON size limits. Everything happens in a private temporary folder; the real
/// ~/Movies/CaptureOnly is never touched.
final class SecurityTests: XCTestCase {
    private var folder: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        folder = fm.temporaryDirectory.appendingPathComponent("captureonly-security-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: folder)
    }

    private func permissions(_ url: URL) throws -> Int16 {
        let value = try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        return try XCTUnwrap(value).int16Value & 0o777
    }

    private func makeFile(_ name: String, in dir: URL? = nil, bytes: Int = 4) throws -> URL {
        let url = (dir ?? folder).appendingPathComponent(name)
        try Data(repeating: 0x20, count: bytes).write(to: url)
        return url
    }

    // MARK: Permissions helper

    func testPrepareFolderCreatesOwnerOnly() throws {
        let recordings = folder.appendingPathComponent("Movies/CaptureOnly", isDirectory: true)
        try RecordingFiles.prepareFolder(at: recordings)
        XCTAssertEqual(try permissions(recordings), 0o700)
    }

    func testPrepareFolderTightensExistingFolderButNotItsParent() throws {
        let parent = folder.appendingPathComponent("Movies", isDirectory: true)
        let recordings = parent.appendingPathComponent("CaptureOnly", isDirectory: true)
        try fm.createDirectory(at: recordings, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: recordings.path)
        try RecordingFiles.prepareFolder(at: recordings)
        XCTAssertEqual(try permissions(recordings), 0o700)
        XCTAssertEqual(try permissions(parent), 0o755, "the parent folder is never changed")
    }

    func testPrepareFolderLeavesSymlinkTargetAlone() throws {
        let shared = folder.appendingPathComponent("Shared", isDirectory: true)
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shared.path)
        let link = folder.appendingPathComponent("CaptureOnly")
        try fm.createSymbolicLink(at: link, withDestinationURL: shared)
        try RecordingFiles.prepareFolder(at: link)
        XCTAssertEqual(try permissions(shared), 0o755)
    }

    func testProtectFile() throws {
        let file = try makeFile("Recording.cursor.json")
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try RecordingFiles.protectFile(at: file)
        XCTAssertEqual(try permissions(file), 0o600)
    }

    func testIsInside() {
        let base = URL(fileURLWithPath: "/Users/x/Movies/CaptureOnly")
        XCTAssertTrue(RecordingFiles.isInside(URL(fileURLWithPath: "/Users/x/Movies/CaptureOnly/a.mov"), folder: base))
        XCTAssertTrue(RecordingFiles.isInside(URL(fileURLWithPath: "/Users/x/Movies/CaptureOnly/sub/a.mov"), folder: base))
        XCTAssertFalse(RecordingFiles.isInside(URL(fileURLWithPath: "/Users/x/Movies/CaptureOnly2/a.mov"), folder: base))
        XCTAssertFalse(RecordingFiles.isInside(URL(fileURLWithPath: "/Users/x/Movies/a.mov"), folder: base))
        XCTAssertFalse(RecordingFiles.isInside(URL(fileURLWithPath: "/Users/x/Movies/CaptureOnly/../a.mov"), folder: base))
        XCTAssertFalse(RecordingFiles.isInside(base, folder: base))
    }

    // MARK: Partial recordings

    func testPartialNames() {
        let screen = URL(fileURLWithPath: "/m/Recording 2026-01-01 at 10.00.00.mov")
        XCTAssertEqual(RecordingFiles.partialURL(for: screen).lastPathComponent, "Recording 2026-01-01 at 10.00.00.partial.mov")
        let webcam = WebcamTrackInfo.videoURL(forVideo: screen)
        XCTAssertEqual(RecordingFiles.partialURL(for: webcam).lastPathComponent, "Recording 2026-01-01 at 10.00.00.webcam.partial.mov")
        XCTAssertTrue(RecordingFiles.isPartialFile(RecordingFiles.partialURL(for: screen)))
        XCTAssertTrue(RecordingFiles.isPartialFile(RecordingFiles.partialURL(for: webcam)))
        XCTAssertFalse(RecordingFiles.isPartialFile(screen))
        XCTAssertFalse(RecordingFiles.isPartialFile(webcam))
        let mic = MicTrackInfo.audioURL(forVideo: screen)
        XCTAssertEqual(RecordingFiles.partialURL(for: mic).lastPathComponent, "Recording 2026-01-01 at 10.00.00.mic.partial.m4a")
        XCTAssertTrue(RecordingFiles.isPartialFile(RecordingFiles.partialURL(for: mic)))
        XCTAssertFalse(RecordingFiles.isPartialFile(mic))
        XCTAssertFalse(RecordingFiles.isPartialFile(MicTrackInfo.url(forVideo: screen)))
    }

    func testLeftoverPartialsGoToTheBinOthersStay() throws {
        let partial = try makeFile("Recording A.partial.mov")
        let webcamPartial = try makeFile("Recording A.webcam.partial.mov")
        let micPartial = try makeFile("Recording A.mic.partial.m4a")
        let keep = [try makeFile("Recording B.mov"), try makeFile("Recording B.webcam.mov"),
                    try makeFile("Recording B.cursor.json"), try makeFile("Recording B.webcam.json"),
                    try makeFile("Recording B.mic.m4a"), try makeFile("Recording B.mic.json"),
                    try makeFile("Recording B.ssproject.json"), try makeFile("partial.mov"), try makeFile("partial.m4a")]
        let bin = try RedTeam.makeTempFolder("security-bin")
        defer { try? fm.removeItem(at: bin) }
        RecordingFiles.cleanUpAtLaunch(folder: folder, temporaryFolder: bin, bin: RedTeam.bin(in: bin))
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: bin.path)),
                       [partial.lastPathComponent, webcamPartial.lastPathComponent, micPartial.lastPathComponent], "never deleted for good")
        XCTAssertFalse(fm.fileExists(atPath: micPartial.path))
        XCTAssertFalse(fm.fileExists(atPath: partial.path))
        XCTAssertFalse(fm.fileExists(atPath: webcamPartial.path))
        for url in keep { XCTAssertTrue(fm.fileExists(atPath: url.path), url.lastPathComponent) }
    }

    func testLeftoverExportFoldersAreDeletedOthersKept() throws {
        // HISTORICAL NAMES: older versions (called ScreenStudioLite then) made these export folders.
        // A stand-in for the system's "TemporaryItems" folder (the real one may not be listable here).
        let items = folder.appendingPathComponent("Items", isDirectory: true)
        let own = folder.appendingPathComponent(RecordingFiles.exportWorkFolderPrefix + "1234", isDirectory: true)
        let system = items.appendingPathComponent("NSIRD_ScreenStudioLite_AbCd", isDirectory: true)
        let other = items.appendingPathComponent("NSIRD_OtherApp_AbCd", isDirectory: true)
        let unrelated = folder.appendingPathComponent("something-else", isDirectory: true)
        for dir in [own, system, other, unrelated] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            _ = try makeFile("export.mp4", in: dir)
        }
        let missing = folder.appendingPathComponent("does-not-exist", isDirectory: true)
        let removed = RecordingFiles.removeLeftoverExportFolders(in: [folder, items, missing])
        XCTAssertEqual(removed.count, 2)
        XCTAssertFalse(fm.fileExists(atPath: own.path))
        XCTAssertFalse(fm.fileExists(atPath: system.path))
        XCTAssertTrue(fm.fileExists(atPath: other.path))
        XCTAssertTrue(fm.fileExists(atPath: unrelated.path))

        let tmp = URL(fileURLWithPath: "/t", isDirectory: true)
        XCTAssertEqual(RecordingFiles.exportWorkFolderLocations(temporaryFolder: tmp).map(\.path), ["/t", "/t/TemporaryItems"])
        XCTAssertTrue(RecordingFiles.isLeftoverExportFolder(name: "(A Document Being Saved By ScreenStudioLite 3)"))
        XCTAssertTrue(RecordingFiles.isLeftoverExportFolder(name: ClaudeConnector.deskPrefix + "1234"), "your words don't stay behind after a crash")
        XCTAssertFalse(RecordingFiles.isLeftoverExportFolder(name: "ScreenStudioLite"))
    }

    // MARK: JSON size limits

    /// A sparse file of `bytes` length (instant, takes no disk space).
    private func makeBigFile(_ name: String, bytes: Int) throws -> URL {
        let url = try makeFile(name, bytes: 0)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(bytes))
        try handle.close()
        return url
    }

    func testReadWithinLimitAndOverLimit() throws {
        let small = try makeFile("small.json", bytes: 100)
        XCTAssertEqual(try JSONFileLimit.read(small, limit: 100).count, 100)
        XCTAssertThrowsError(try JSONFileLimit.read(small, limit: 99)) { error in
            XCTAssertTrue(error is JSONFileLimit.TooLarge)
            XCTAssertTrue(error.localizedDescription.contains("small.json"))
        }
        XCTAssertThrowsError(try JSONFileLimit.read(folder, limit: 100), "a folder is not a file")
    }

    func testLimitsAreFiftyAndFiveMegabytes() {
        XCTAssertEqual(JSONFileLimit.cursorLogBytes, 50 * 1024 * 1024)
        XCTAssertEqual(JSONFileLimit.smallFileBytes, 5 * 1024 * 1024)
    }

    func testOversizedJSONFilesAreRefused() throws {
        let cursor = try makeBigFile("big.cursor.json", bytes: JSONFileLimit.cursorLogBytes + 1)
        XCTAssertThrowsError(try CursorLog.load(from: cursor)) { XCTAssertTrue($0 is JSONFileLimit.TooLarge) }
        let webcam = try makeBigFile("big.webcam.json", bytes: JSONFileLimit.smallFileBytes + 1)
        XCTAssertThrowsError(try WebcamTrackInfo.load(from: webcam)) { XCTAssertTrue($0 is JSONFileLimit.TooLarge) }
        let mic = try makeBigFile("big.mic.json", bytes: JSONFileLimit.smallFileBytes + 1)
        XCTAssertThrowsError(try MicTrackInfo.load(from: mic)) { XCTAssertTrue($0 is JSONFileLimit.TooLarge) }
    }
}
