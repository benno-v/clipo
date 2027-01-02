import XCTest
@testable import CaptureOnly

/// Release packaging: app icon, credit, and the installer script's safety checks.
final class ReleaseTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testInfoPlistHasVersionIconAndCredit() throws {
        let info = try XCTUnwrap(NSDictionary(contentsOf: root.appendingPathComponent("scripts/Info.plist")) as? [String: Any])
        XCTAssertEqual(info["CFBundleShortVersionString"] as? String, "2.5")
        XCTAssertEqual(info["CFBundleIconFile"] as? String, "AppIcon")
        XCTAssertEqual(info["LSApplicationCategoryType"] as? String, "public.app-category.video")
        let credit = try XCTUnwrap(info["NSHumanReadableCopyright"] as? String)
        XCTAssertTrue(credit.contains("Benjamin Vermeulen"), credit)
    }

    func testAppIconIsA1024PixelSquarePNG() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("assets/AppIcon-1024.png"))
        XCTAssertGreaterThan(data.count, 24)
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], "PNG signature")
        func be32(_ offset: Int) -> Int { data[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) } }
        XCTAssertEqual(be32(16), 1024, "width")
        XCTAssertEqual(be32(20), 1024, "height")
    }

    func testPackagingScriptAddsTheIcon() throws {
        let script = try String(contentsOf: root.appendingPathComponent("scripts/make-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("iconutil -c icns"))
        XCTAssertTrue(script.contains("AppIcon.icns"))
        XCTAssertTrue(script.contains(#"zip -q -X "$APP/Contents/Resources/$SHOWN_NAME.mcpb" manifest.json server.js answer-schema.json icon.png"#), "the app brings its add-on for Claude")
        XCTAssertFalse(script.contains("connect-claude.sh"), "the way through Claude Code is only for someone who has the source code")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("claude-extension").path).filter { !$0.hasPrefix(".") }.sorted(),
                       ["answer-schema.json", "icon.png", "manifest.json", "server.js"], "all of it goes in")
        XCTAssertTrue(script.contains("Contents/Resources/Music/") && script.contains("Contents/Resources/Sounds/"))
        for name in Bed.all.map({ "music/" + $0.id.dropFirst(Bed.prefix.count) }) + Soundtrack.Effect.allCases.map({ "sounds/\($0.rawValue)" }) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/\(name).m4a").path), name)
        }
    }

    /// A second copy would throw away the unfinished files of a recording that is still running.
    func testASecondCopyMakesWayBeforeItTouchesAnything() throws {
        let info = try XCTUnwrap(NSDictionary(contentsOf: root.appendingPathComponent("scripts/Info.plist")) as? [String: Any])
        XCTAssertEqual(info["CFBundleIdentifier"] as? String, OnlyOneCopy.bundleID, "every copy has the same hidden name")
        let launch = try String(contentsOf: root.appendingPathComponent("Sources/CaptureOnly/App/CaptureOnlyApp.swift"), encoding: .utf8)
        let check = try XCTUnwrap(launch.range(of: "OnlyOneCopy.other()")), cleanUp = try XCTUnwrap(launch.range(of: "cleanUpAtLaunch(bin: .mac)")),
            projects = try XCTUnwrap(launch.range(of: "projects.open()"))
        XCTAssertLessThan(check.lowerBound, cleanUp.lowerBound, "first the check, then the clean-up")
        XCTAssertLessThan(cleanUp.lowerBound, projects.lowerBound)
        XCTAssertTrue(launch[check.upperBound..<cleanUp.lowerBound].contains("return"))

        let old = OnlyOneCopy.explanation(otherName: "Capture Only")
        XCTAssertEqual(old.title, "Capture Only is already open")
        XCTAssertTrue(old.text.hasPrefix("It is an older copy of \(Brand.name)."), old.text)
        XCTAssertEqual(OnlyOneCopy.explanation(otherName: nil).title, "\(Brand.name) is already open")
        XCTAssertFalse(OnlyOneCopy.explanation(otherName: Brand.name).text.contains("older"))
    }

    /// Closing the screen file of a long recording can take a while. By then nobody expects to be heard or seen.
    func testEverythingStopsAtTheMomentOfStop() throws {
        let model = try String(contentsOf: root.appendingPathComponent("Sources/CaptureOnly/UI/RecorderModel.swift"), encoding: .utf8)
        let save = try XCTUnwrap(model.range(of: "private func save(because why: String?) async {")),
            close = try XCTUnwrap(model.range(of: "engine.stopRecording()", range: save.upperBound..<model.endIndex))
        for stop in ["mic.letGo(at: end)", "webcam.letGo(at: end)", "inputLogger.letGo()"] {
            XCTAssertTrue(model[save.upperBound..<close.lowerBound].contains(stop), stop)
        }
    }

    /// The window that the app comes in is read-only. So is the temporary place where macOS opens a fresh download.
    func testItGoesInApplicationsFirst() throws {
        XCTAssertTrue(StillPacked.isTemporary(URL(fileURLWithPath: "/System/Library")), "the part of macOS that nobody can change")
        for place in [root, FileManager.default.temporaryDirectory, URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/nowhere at all")] {
            XCTAssertFalse(StillPacked.isTemporary(place), place.path)
        }
        let launch = try String(contentsOf: root.appendingPathComponent("Sources/CaptureOnly/App/CaptureOnlyApp.swift"), encoding: .utf8)
        let check = try XCTUnwrap(launch.range(of: "guard !StillPacked.isTemporary(Bundle.main.bundleURL) else { return StillPacked.sayWhatToDo() }")),
            other = try XCTUnwrap(launch.range(of: "OnlyOneCopy.other()"))
        XCTAssertLessThan(check.lowerBound, other.lowerBound)
    }

    func testPackagingNeverTouchesACopyThatIsOpen() throws {
        let script = try String(contentsOf: root.appendingPathComponent("scripts/make-app.sh"), encoding: .utf8)
        let parts = script.components(separatedBy: "\n    stop_if_open\n")
        XCTAssertEqual(parts.count, 3, "before the build, and again just before the app is replaced")
        XCTAssertTrue(script.contains(#"if is_open "$APP"; then"#))
        XCTAssertTrue(parts.last?.contains(#"if is_open "$old"; then echo "    left alone, because it is open: $old"; else rm -rf "$old"; fi"#) == true,
                      "an older copy with another name may stay open")
        XCTAssertFalse(parts.dropLast().joined().contains("rm -rf"), "nothing is removed before the check")
    }

    /// The app for other people runs on both kinds of Mac, can't start a script and says nothing about you or your Mac.
    func testTheAppForOtherPeople() throws {
        let script = try String(contentsOf: root.appendingPathComponent("scripts/make-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("for chip in arm64 x86_64; do") && script.contains("-Xswiftc -DFOR_SHARING"))
        XCTAssertTrue(script.contains(#"strip -S -x "$APP/Contents/MacOS/$APP_NAME""#), "where the code was on this Mac is taken out")
        // macOS keeps the permissions after an update when the certificate is still the same one.
        XCTAssertTrue(script.contains("\nBENS_NUMBER=\"199C6859E070F6C76426CAB800B60A79B28692BF\"\n"), "with another one, everybody who has \(Brand.name) has to allow everything again")
        let bens = try XCTUnwrap(script.range(of: #"elif grep -qx "$BENS_NUMBER" <<< "$NUMBERS"; then"#)), sharing = try XCTUnwrap(script.range(of: #"elif [[ -n "$FOR_SHARING" ]]; then"#)),
            own = try XCTUnwrap(script.range(of: #"elif [[ -n "$NUMBERS" ]]; then"#)), build = try XCTUnwrap(script.range(of: "swift build -c release"))
        XCTAssertTrue(bens.lowerBound < sharing.lowerBound && own.lowerBound < build.lowerBound, "it is known before the build, which takes minutes")
        XCTAssertTrue(script[sharing.upperBound..<own.lowerBound].contains("exit 1"), "a certificate of your own isn't good enough for other people")
        let signed = try XCTUnwrap(script.range(of: "codesign --verify --strict")), checks = script[signed.upperBound...]
        XCTAssertTrue(checks.contains(#"if [[ "$(lipo -archs "$PROGRAM" | xargs -n1 | sort | xargs)" != "arm64 x86_64" ]]; then"#))
        XCTAssertTrue(checks.contains(#"-R="identifier \"com.benvermeulen.CaptureOnly\" and certificate leaf = H\"$BENS_NUMBER\"" "$APP""#), "what macOS asks itself after an update")
        XCTAssertTrue(checks.contains(#""$ROOT/scripts/check-hidden.sh" "$APP""#), "and there is nothing in it that people aren't told about")
        XCTAssertTrue(checks.contains(#""$ROOT/scripts/check-private.sh" "$APP""#), "the finished app is checked, with its signature")
    }

    private func check(_ script: String, _ words: String...) throws -> (passes: Bool, says: String) {
        let process = Process(), said = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [root.appendingPathComponent("scripts/\(script)").path] + words
        process.standardOutput = said
        process.standardError = said
        try process.run()
        let text = try said.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return (process.terminationStatus == 0, String(decoding: text, as: UTF8.self))
    }

    /// Your own app can start a script, so the check has to stop for that one.
    func testTheCheckForHiddenThings() throws {
        let folder = try RedTeam.makeTempFolder("hidden"), app = folder.appendingPathComponent("\(Brand.name).app")
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = app.appendingPathComponent("Contents/MacOS/CaptureOnly")
        try FileManager.default.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("CaptureOnly"), to: program)
        try Data("x".utf8).write(to: app.appendingPathComponent("Contents/helper"))
        let found = try check("check-hidden.sh", app.path)
        XCTAssertFalse(found.passes)
        XCTAssertTrue(found.says.contains("A file that doesn't belong in it: ./Contents/helper\n"), found.says)
        XCTAssertFalse(found.says.contains("belong in it: ./Contents/MacOS"), found.says)
        XCTAssertTrue(found.says.contains("Something it should never use: NSUserUnixTask"), found.says)
    }

    /// Tries it on made-up files. The words are put together here, so that this file doesn't have them in it.
    func testTheCheckForPersonalDetails() throws {
        let folder = try RedTeam.makeTempFolder("private")
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertFalse(try check("check-private.sh", folder.path).passes, "there was nothing to look at, so it can't say that all is well")
        try Data("Made by Benjamin Vermeulen. https://www.youtube.com/@SIwithBen https://substack.com/@benjaminvermeulen \0\u{1}@2x.png".utf8).write(to: folder.appendingPathComponent("fine"))
        let fine = try check("check-private.sh", folder.path)
        XCTAssertTrue(fine.passes, "a name in the credits and links are meant to be there: \(fine.says)")
        let home = "/Us" + "ers/jane/code", file = folder.appendingPathComponent("a b")
        let disk = try XCTUnwrap(URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
        for (what, data) in [("an address", Data("\0\u{2}jane.doe@exam".utf8) + Data("ple.com\0".utf8)), ("a folder", Data("x\0\(home)\0".utf8)),
                             ("the ID of this Mac's disk", Data(disk.utf8)),
                             ("your temporary folder", Data(("/private/var/fol" + "ders/a1/b2c3/T/rw.dmg").utf8)),
                             ("a folder, two bytes for every letter", try XCTUnwrap(home.data(using: .utf16BigEndian))),
                             ("a folder at the start of a big file", Data(home.utf8) + Data(count: 5_000_000) + Data(repeating: 65, count: 5_000_000))] {
            try data.write(to: file)
            let found = try check("check-private.sh", folder.path)
            XCTAssertFalse(found.passes, what)
            XCTAssertTrue(found.says.contains("a b has:"), found.says)
        }
    }

    /// The same for the code and for who made each change, because everybody sees those too.
    func testTheCheckForPersonalDetailsInTheCode() throws {
        let folder = try RedTeam.makeTempFolder("code"), somebody = "1+jane@users.noreply.github.com", mac = "Janes-" + "MacBook-Air.local"
        defer { try? FileManager.default.removeItem(at: folder) }
        func git(_ words: String...) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", folder.path] + words
            // Nothing from your own settings, such as a signature that asks for a password.
            process.environment = ProcessInfo.processInfo.environment.merging(["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]) { $1 }
            process.standardError = Pipe()
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, words.joined(separator: " "))
        }
        func change(_ text: String, by address: String) throws {
            try Data(text.utf8).write(to: folder.appendingPathComponent("notes.md"))
            try git("add", "notes.md")
            try git("-c", "user.name=Jane", "-c", "user.email=\(address)", "commit", "-q", "-m", "A change")
        }
        try git("init", "-q")
        try change("Write to somebody@example.com, or look in /Users/<you>.", by: somebody)
        try Data(("/Us" + "ers/jane").utf8).write(to: folder.appendingPathComponent("not in Git"))
        let fine = try check("check-private.sh", "--code", folder.path)
        XCTAssertTrue(fine.passes, fine.says)
        for text in ["/Us" + "ers/jane/code", "ssh \(mac)", "sk-" + "ant-api03-abcdefghijkl", "https://claude.ai/" + "code/session_0123456789"] {
            try change(text, by: somebody)
            let found = try check("check-private.sh", "--code", folder.path)
            XCTAssertFalse(found.passes, text)
            XCTAssertTrue(found.says.contains("notes.md has:"), found.says)
        }
        let before = try check("check-private.sh", "--history", folder.path)
        XCTAssertTrue(before.passes, before.says)
        // A key from a keychain has no words in it, so that goes by its name.
        try change("Fine", by: somebody)
        try Data([0x30, 0x82]).write(to: folder.appendingPathComponent("signing.p12"))
        try git("add", "-f", "signing.p12")
        XCTAssertTrue(try check("check-private.sh", "--code", folder.path).says.contains("signing.p12 has: a key"))
        try git("rm", "-q", "--cached", "signing.p12")
        try change("Also fine", by: "jane@\(mac)")
        XCTAssertTrue(try check("check-private.sh", "--code", folder.path).passes)
        let after = try check("check-private.sh", "--history", folder.path)
        XCTAssertFalse(after.passes)
        XCTAssertTrue(after.says.contains("The history has: jane@\(mac)"), after.says)
    }

    func testNothingPersonalInTheCodeOfThisApp() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path), "only Git knows which files belong to it")
        let found = try check("check-private.sh", "--code")
        XCTAssertTrue(found.passes, found.says)
    }

    func testInstallerScript() throws {
        let script = try String(contentsOf: root.appendingPathComponent("scripts/make-dmg.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains(#"./scripts/make-app.sh share "$STAGING""#), "always a fresh build of the app for other people, which checks the finished app")
        XCTAssertTrue(script.contains("set -euo pipefail"), "and stops when that says no")
        XCTAssertTrue(script.contains("shasum -a 256"), "writes a checksum")
        XCTAssertTrue(script.contains("ln -s /Applications"), "drag-to-Applications layout")
        XCTAssertTrue(script.contains(#"GUIDE="How to install.pdf""#), "first-open steps inside the installer")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/installer/How to install.pdf").path))
        let install = try String(contentsOf: root.appendingPathComponent("docs/INSTALL.md"), encoding: .utf8)
        XCTAssertTrue(install.contains("Open Anyway"))
        // The guides name the file that the script makes: no spaces, so a link to it stays in one piece.
        XCTAssertTrue(script.contains(#"DMG="$ROOT/build/${NAME// /-}-$VERSION.dmg""#))
        XCTAssertTrue(install.contains(Brand.name.replacingOccurrences(of: " ", with: "-") + "-2.5.dmg"))
        // Apple's notary service is only contacted when Ben turns it on.
        XCTAssertTrue(script.contains(#"if [[ -n "${CAPTURE_ONLY_NOTARY_PROFILE:-}" ]]"#))
        // What people get is opened and looked at before it goes into build/.
        let look = try XCTUnwrap(script.range(of: #""$ROOT/scripts/check-private.sh" "$LOOK""#)), done = try XCTUnwrap(script.range(of: #"mv -f "$MADE" "$DMG""#))
        XCTAssertLessThan(look.lowerBound, done.lowerBound)
        let layout = try XCTUnwrap(script.range(of: #"! has_layout "$LOOK""#))
        XCTAssertLessThan(layout.lowerBound, done.lowerBound, "Finder saves the look of the window in its own time, and once that was too late")
        // The .zip has the app from that same installer in it, and is opened too.
        let zip = try XCTUnwrap(script.range(of: #"ditto -c -k --norsrc --noextattr --keepParent "$LOOK/$NAME.app" "$MADE_ZIP""#)),
            same = try XCTUnwrap(script.range(of: #"diff -r "$LOOK/$NAME.app" "$WORK/unpacked/$NAME.app""#))
        XCTAssertLessThan(look.lowerBound, zip.lowerBound)
        XCTAssertLessThan(same.lowerBound, done.lowerBound)
        let bare = try XCTUnwrap(script.range(of: "xattr -c \"$MADE\" \"$MADE_ZIP\"\nchmod 444 \"$MADE\" \"$MADE_ZIP\"\n"))
        XCTAssertTrue(same.lowerBound < bare.lowerBound && bare.lowerBound < done.lowerBound, "macOS puts the ID of the Mac's disk on an installer that is opened, unless it is read-only")
        XCTAssertFalse(script.contains("build/$NAME.app"), "your own app is left alone")
        XCTAssertTrue(script.contains(#"WORK="$(mktemp -d /private/tmp/installer.XXXXXX)""#), "Finder writes down where it was made")
    }

    /// Finder opened the window at every build, in the middle of Ben's work. So its look is kept, and Finder
    /// only makes it again when it has to be different.
    func testTheInstallerWindowStaysClosedWhileBuilding() throws {
        let script = try String(contentsOf: root.appendingPathComponent("scripts/make-dmg.sh"), encoding: .utf8)
        let same = try XCTUnwrap(script.range(of: #"if ! cmp -s "$WORK/window.applescript" "$LAYOUT.applescript"; then"#))
        for opens in [#"osascript "$WORK/window.applescript""#, #"hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG""#] {
            XCTAssertLessThan(same.lowerBound, try XCTUnwrap(script.range(of: opens)).lowerBound, opens)
        }
        let kept = root.appendingPathComponent("assets/installer/window-layout"), info = try XCTUnwrap(NSDictionary(contentsOf: root.appendingPathComponent("scripts/Info.plist")))
        let disk = "\(Brand.name) \(try XCTUnwrap(info["CFBundleShortVersionString"] as? String))", look = try Data(contentsOf: kept)
        let told = try String(contentsOf: kept.appendingPathExtension("applescript"), encoding: .utf8)
        // Finder finds the background by the name of the disk, so both files have to be made for this version. Changing the name in them doesn't do that.
        XCTAssertTrue(told.contains("tell disk \"\(disk)\""), "a new version needs a new look. Run make-dmg.sh once, and keep both files of the window")
        XCTAssertNotNil(look.range(of: Data(disk.utf8)), "this look is of another version. Run make-dmg.sh once, and keep both files of the window")
        XCTAssertNotNil(look.range(of: Data("00000000-0000-0000-0000-000000000000".utf8)), "Finder also writes down the ID of the disk in the Mac, and that is taken out")
    }

    /// The installer's links: every active line is "Label | https://address" with a plain label.
    func testInstallerLinksAreSafeHTTPSAddresses() throws {
        let text = try String(contentsOf: root.appendingPathComponent("assets/installer/links.txt"), encoding: .utf8)
        let active = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        XCTAssertFalse(active.isEmpty, "at least one link")
        XCTAssertLessThanOrEqual(active.count, 6, "room for six links")
        let window = try String(contentsOf: root.appendingPathComponent("assets/installer/window-layout.applescript"), encoding: .utf8)
        XCTAssertEqual(window.components(separatedBy: ".webloc\"").count - 1, active.count, "each has its place in the window")
        for (name, link) in [("YouTube", Links.youTube), ("X", Links.x), ("Substack", Links.substack), ("GitHub", Links.gitHub)] {
            XCTAssertTrue(active.contains("\(name) | \(link.absoluteString)"), "Settings and the installer send people to the same place: \(name)")
        }
        for line in active {
            let parts = line.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            XCTAssertEqual(parts.count, 2, line)
            guard parts.count == 2 else { continue }
            XCTAssertNotNil(parts[0].range(of: #"^[A-Za-z0-9 ]{1,24}$"#, options: .regularExpression), "label: \(parts[0])")
            XCTAssertNotNil(parts[1].range(of: #"^https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~@%+/=?&-]*)?$"#, options: .regularExpression),
                            "address: \(parts[1])")
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/installer/icons/\(parts[0]).png").path),
                          "platform icon for \(parts[0])")
            XCTAssertTrue(window.contains("item \"\(parts[0]).webloc\""), "\(parts[0]) has no place in the window yet. Run make-dmg.sh once, and keep both files of the window")
            XCTAssertFalse(parts[1].uppercased().contains("HANDLE") || parts[1].contains("NAME.") || parts[1].contains("ADDRESS"),
                           "no placeholder left in: \(parts[1])")
        }
    }

    func testInstallerBackgroundSizes() throws {
        func size(_ name: String) throws -> (Int, Int) {
            let data = try Data(contentsOf: root.appendingPathComponent("assets/installer/\(name)"))
            func be32(_ o: Int) -> Int { data[o..<o + 4].reduce(0) { $0 << 8 | Int($1) } }
            return (be32(16), be32(20))
        }
        XCTAssertTrue(try size("background.png") == (660, 560))
        XCTAssertTrue(try size("background@2x.png") == (1320, 1120))
        let script = try String(contentsOf: root.appendingPathComponent("scripts/make-dmg.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("links.txt") && script.contains("URL_PATTERN"), "links are checked before use")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/installer/icons/How to install.png").path),
                      "the install guide has its own icon")
        XCTAssertTrue(script.contains("{200, 120, 860, 708}"), "window matches the 660 x 560 background")
    }
}
