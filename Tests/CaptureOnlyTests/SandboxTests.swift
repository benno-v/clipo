import CoreGraphics
import XCTest
@testable import CaptureOnly

/// Milestone 14: the App Sandbox and a cursor log that only covers the recorded screen.
/// Nothing here touches the real ~/Movies/CaptureOnly.
final class SandboxTests: XCTestCase {
    private var scripts: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts", isDirectory: true)
    }

    // MARK: Entitlements

    func testSandboxIsOnWithOnlyTheNeededAccess() throws {
        let entitlements = try XCTUnwrap(NSDictionary(contentsOf: scripts.appendingPathComponent("CaptureOnly.entitlements")) as? [String: Any])
        XCTAssertEqual(entitlements["com.apple.security.app-sandbox"] as? Bool, true, "App Sandbox on")
        XCTAssertEqual(entitlements["com.apple.security.assets.movies.read-write"] as? Bool, true, "Movies folder only")
        XCTAssertEqual(entitlements["com.apple.security.device.camera"] as? Bool, true)
        XCTAssertEqual(entitlements["com.apple.security.device.audio-input"] as? Bool, true)
        XCTAssertEqual(entitlements["com.apple.security.files.user-selected.read-write"] as? Bool, true, "the folder that you choose to work from, and a clip or song that you pick")
        XCTAssertEqual(entitlements.count, 5, "nothing else")
        for key in entitlements.keys {
            XCTAssertFalse(key.contains("network"), "no network access: \(key)")
            XCTAssertFalse(key.contains("files.all"), "only what you picked: \(key)")
            XCTAssertFalse(key.contains("temporary-exception"), "no sandbox exceptions: \(key)")
            XCTAssertFalse(key.contains("cs.disable") || key.contains("cs.allow"), "hardened runtime not weakened: \(key)")
            XCTAssertFalse(key.contains("downloads") || key.contains("pictures") || key.contains("music"), "only Movies: \(key)")
        }
    }

    func testPackagingScriptRefusesAWeakenedApp() throws {
        let script = try String(contentsOf: scripts.appendingPathComponent("make-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("--options runtime"), "hardened runtime kept")
        let signed = try XCTUnwrap(script.range(of: "codesign --force")), checks = script[signed.upperBound...]
        XCTAssertTrue(checks.contains("runtime"), "checks that the finished app has the hardened runtime")
        XCTAssertTrue(checks.contains(#"for chip in $(lipo -archs "$PROGRAM"); do"#), "and that in the program for each kind of Mac")
        XCTAssertTrue(checks.contains(#"[[ "$(codesign -d --architecture "$chip" --entitlements - --xml "$APP" 2>/dev/null | permissions)" != "$(permissions < "$ROOT/scripts/CaptureOnly.entitlements")" ]]"#),
                      "checks that the finished app may do exactly what is in the file, and nothing more")
        XCTAssertEqual(checks.components(separatedBy: "exit 1").count, 4, "two for every app, and one more for the app for other people")
        XCTAssertTrue(script.contains("\nset -euo pipefail\n"), "so it also stops when check-hidden.sh or check-private.sh finds something in that one")
    }

    // MARK: Recordings folder

    func testEarlierRecordingsAreInTheRealMoviesFolderNotTheContainer() {
        let folder = RecordingFiles.earlierFolder.path
        XCTAssertFalse(folder.contains("/Library/Containers/"), folder)
        XCTAssertTrue(folder.hasSuffix("/Movies/CaptureOnly"), folder)
        XCTAssertTrue(folder.hasPrefix(RecordingFiles.realHomeDirectory.path), folder)
        XCTAssertFalse(folder.contains("ScreenStudioLite"), "never the old folder")
    }

    func testRealHomeDirectoryIsAnAbsolutePath() {
        let home = RecordingFiles.realHomeDirectory.path
        XCTAssertTrue(home.hasPrefix("/"), home)
        XCTAssertFalse(home.contains("/Library/Containers/"), home)
    }

    // MARK: Cursor log only on the recorded screen

    /// A main display of 1512 × 982 points at the origin, and a second monitor to its right.
    private let mainDisplay = CGRect(x: 0, y: 0, width: 1512, height: 982)

    func testPointsOnTheRecordedDisplayAreKept() {
        XCTAssertTrue(InputLogger.isOnRecordedDisplay(CGPoint(x: 0, y: 0), frame: mainDisplay))
        XCTAssertTrue(InputLogger.isOnRecordedDisplay(CGPoint(x: 756, y: 491), frame: mainDisplay))
        XCTAssertTrue(InputLogger.isOnRecordedDisplay(CGPoint(x: 1511.9, y: 981.9), frame: mainDisplay))
    }

    func testPointsOnAnotherDisplayAreDropped() {
        // Second monitor to the right, one above, and one to the left (negative coordinates).
        XCTAssertFalse(InputLogger.isOnRecordedDisplay(CGPoint(x: 1512, y: 100), frame: mainDisplay))
        XCTAssertFalse(InputLogger.isOnRecordedDisplay(CGPoint(x: 2400, y: 500), frame: mainDisplay))
        XCTAssertFalse(InputLogger.isOnRecordedDisplay(CGPoint(x: 300, y: -200), frame: mainDisplay))
        XCTAssertFalse(InputLogger.isOnRecordedDisplay(CGPoint(x: -1, y: 10), frame: mainDisplay))
    }

    func testRecordedDisplayThatIsNotTheMainOne() {
        let second = CGRect(x: 1512, y: -100, width: 1920, height: 1080)
        XCTAssertTrue(InputLogger.isOnRecordedDisplay(CGPoint(x: 2000, y: 0), frame: second))
        XCTAssertFalse(InputLogger.isOnRecordedDisplay(CGPoint(x: 700, y: 400), frame: second))
    }

    func testOddPointsAreDropped() {
        XCTAssertFalse(InputLogger.isOnRecordedDisplay(CGPoint(x: CGFloat.nan, y: 10), frame: mainDisplay))
        XCTAssertFalse(InputLogger.isOnRecordedDisplay(CGPoint(x: 10, y: CGFloat.infinity), frame: mainDisplay))
    }
}
