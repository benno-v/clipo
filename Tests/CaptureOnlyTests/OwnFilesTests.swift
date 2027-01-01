import Foundation
import XCTest
@testable import CaptureOnly

/// Clips and music that you bring in yourself. The app works with a copy that only you can read.
/// It never changes or deletes the original, and never goes looking anywhere else.
final class OwnFilesTests: XCTestCase {
    /// A broken file can say anything about how long it is. That is shown, and never stops the app.
    func testLengthsThatCantBe() {
        XCTAssertEqual([0, 5, 65, 3725].map(clock), ["0:00", "0:05", "1:05", "1:02:05"])
        XCTAssertEqual([-5, .nan, -.infinity].map(clock), ["0:00", "0:00", "0:00"])
        XCTAssertEqual([.infinity, 1e300].map(clock), ["99:59:59", "99:59:59"])
    }

    private var recordings: URL!
    /// Where the app kept them before there were projects. In a project, the folders are just inside it.
    private var project: Project { .earlier(in: recordings) }
    private var elsewhere: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        recordings = try RedTeam.makeTempFolder("own-files")
        elsewhere = try RedTeam.makeTempFolder("own-files-elsewhere")
    }

    override func tearDownWithError() throws {
        for folder in [recordings, elsewhere] { try? fm.removeItem(at: XCTUnwrap(folder)) }
    }

    private func original(_ name: String, _ text: String = "video") throws -> URL {
        let url = elsewhere.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    func testAFileIsCopiedPrivatelyAndTheOriginalStaysAsItWas() throws {
        let desk = try original("My desk.MOV")
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: desk.path)
        let name = try OwnFiles.add(desk, as: .clip, in: project)
        XCTAssertEqual(name, "My desk.mov")
        let copy = try XCTUnwrap(OwnFiles.find(name, .clip, in: project))
        XCTAssertTrue(copy.path.hasSuffix("/Your files/Clips/My desk.mov"))
        XCTAssertEqual(try Data(contentsOf: copy), Data("video".utf8))
        XCTAssertEqual(try RedTeam.permissions(copy), 0o600)
        XCTAssertEqual(try RedTeam.permissions(copy.deletingLastPathComponent()), 0o700)
        XCTAssertEqual(try Data(contentsOf: desk), Data("video".utf8))
        XCTAssertEqual(try RedTeam.permissions(desk), 0o444)

        XCTAssertEqual(try OwnFiles.add(desk, as: .clip, in: project), name, "the same file twice is one copy")
        XCTAssertEqual(try OwnFiles.add(copy, as: .clip, in: project), name, "also when you pick the copy itself")
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: desk.path)
        XCTAssertEqual(try OwnFiles.add(original("My desk.MOV", "another one"), as: .clip, in: project), "My desk 2.mov")
        XCTAssertEqual(Set(OwnFiles.all(.clip, in: project)), ["My desk.mov", "My desk 2.mov"])
        XCTAssertEqual(try Data(contentsOf: copy), Data("video".utf8), "never replaced")
        XCTAssertEqual(OwnFiles.all(.music, in: project), [])
    }

    func testOnlyVideosAndMusicAreTaken() throws {
        XCTAssertEqual(OwnFiles.kind(of: URL(fileURLWithPath: "/a/b.MP4")), .clip)
        XCTAssertEqual(OwnFiles.kind(of: URL(fileURLWithPath: "/a/b.mp3")), .music)
        XCTAssertNil(OwnFiles.kind(of: URL(fileURLWithPath: "/a/b.app")))
        XCTAssertThrowsError(try OwnFiles.add(original("notes.txt"), as: .clip, in: project))
        XCTAssertThrowsError(try OwnFiles.add(original("song.mp3"), as: .clip, in: project))
        let link = elsewhere.appendingPathComponent("link.mov")
        try fm.createSymbolicLink(at: link, withDestinationURL: original("real.mov"))
        XCTAssertThrowsError(try OwnFiles.add(link, as: .clip, in: project), "a link could lead anywhere")
        XCTAssertEqual(OwnFiles.all(.clip, in: project), [])
    }

    /// A saved file can say anything. A name in it can only ever mean a copy in your own folder.
    func testANameNeverLeadsOutOfTheFolder() throws {
        let secret = try original("secret.mov")
        _ = try OwnFiles.add(original("ok.mov"), as: .clip, in: project)
        let folder = project.folder(.clips)
        for name in ["../secret.mov", "/etc/passwd", secret.path, "..", ".mov", "", "a/b.mov", "a:b.mov", "ok.partial.mov", "ok.txt", ".hidden.mov", "ok\n.mov",
                     String(repeating: "a", count: 300) + ".mov"] {
            XCTAssertNil(OwnFiles.find(name, .clip, in: project), name)
        }
        try fm.createSymbolicLink(at: folder.appendingPathComponent("trap.mov"), withDestinationURL: secret)
        XCTAssertNil(OwnFiles.find("trap.mov", .clip, in: project))
        XCTAssertEqual(OwnFiles.all(.clip, in: project), ["ok.mov"])
        XCTAssertEqual(try OwnFiles.add(original("trap.mov"), as: .clip, in: project), "trap 2.mov", "never through a link")
        XCTAssertEqual(try Data(contentsOf: secret), Data("video".utf8))

        // The folder itself swapped for a link to somewhere else.
        try fm.removeItem(at: folder)
        try fm.createSymbolicLink(at: folder, withDestinationURL: elsewhere)
        XCTAssertNil(OwnFiles.find("secret.mov", .clip, in: project))
        XCTAssertThrowsError(try OwnFiles.add(original("new.mov"), as: .clip, in: project))
    }

    func testOddNamesBecomeSafeOnes() throws {
        for (odd, safe) in [("a:b.mov", "a b.mov"), ("x.partial.mov", "x.mov"), ("line\nbreak.mov", "line break.mov"), (".hidden.mov", "hidden.mov")] {
            XCTAssertEqual(try OwnFiles.add(original(odd, odd), as: .clip, in: project), safe, odd)
        }
    }

    /// Half a copy has a hidden name of its own. So a file that you put there yourself always stays, whatever it is called.
    func testOnlyUnfinishedCopiesAreCleanedUp() throws {
        _ = try OwnFiles.add(original("ok.mov"), as: .clip, in: project)
        let folder = project.folder(.clips), yours = folder.appendingPathComponent("yours.partial.mov")
        try Data("yours".utf8).write(to: yours)
        XCTAssertEqual(try OwnFiles.add(yours, as: .clip, in: project), "yours.mov")
        try Data("half".utf8).write(to: folder.appendingPathComponent(Project.hidden()))
        project.removeHalfMade()
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: folder.path)), ["ok.mov", "yours.partial.mov", "yours.mov"])
        XCTAssertEqual(try Data(contentsOf: yours), Data("yours".utf8), "also when you pick that file itself")
    }

    /// Music in a saved file is one of the app's own or a name in your music folder.
    func testMusicIsCheckedBeforeUse() {
        XCTAssertEqual(Music(track: "app:drift", loudness: 7).checked, Music(track: "app:drift", loudness: 1))
        XCTAssertEqual(Music(track: "My song.mp3", loudness: .nan).checked, Music(track: "My song.mp3"))
        for track in ["app:other", "../x.mp3", "x.mov", ""] { XCTAssertNil(Music(track: track).checked, track) }
    }
}
