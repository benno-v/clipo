import XCTest
@testable import CaptureOnly

extension DirectingModel {
    /// A room with a stand-in for Claude, asked the way Claude Code is asked. What it throws away stays where it is.
    convenience init(claude: any CutWriting, defaults: UserDefaults, project: Project? = nil, bin: Bin = Bin { _ in },
                     hear: @escaping Hearing = { try await Transcriber.words(in: $0, progress: $1) }) {
        let nowhere = Mailbox(folder: FileManager.default.temporaryDirectory.appendingPathComponent("no-mailbox-\(UUID().uuidString)"))
        // Nobody else picks this way for you.
        if claude.isReady { defaults.set(ClaudeLink.Way.code.rawValue, forKey: "claude.way") }
        self.init(claude: ClaudeLink(code: claude, mailbox: nowhere, mac: MadeUpMac().mac, defaults: defaults, extensionFile: nil), defaults: defaults, project: project,
                  bin: bin, hear: hear)
    }
}

/// Gives fixed answers, one after the other, and remembers what it was asked.
final class StandInClaude: CutWriting, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String]
    private var asked: [String] = []
    private var isHeld = false

    init(_ answers: [String]) { self.answers = answers }

    var isReady: Bool { true }
    var questions: [String] { lock.withLock { asked } }
    /// While this is true it is still thinking.
    var isThinking: Bool {
        get { lock.withLock { isHeld } }
        set { lock.withLock { isHeld = newValue } }
    }

    func reply(to prompt: String) async throws -> CutReply {
        let answer = lock.withLock {
            asked.append(prompt)
            return answers.isEmpty ? "" : answers.removeFirst()
        }
        while isThinking { try await Task.sleep(for: .milliseconds(20)) }
        return try ClaudeConnector.decode(Data(answer.utf8))
    }
}

/// A Mac where no app opens and the real clipboard isn't touched. It remembers what it was asked.
@MainActor
final class MadeUpMac {
    var hasClaudeApp = false
    var opens = true
    private(set) var opened: [URL] = []
    private(set) var openedFiles: [URL] = []
    private(set) var clipboard = ""
    /// Somebody copied a picture, or macOS doesn't let the app look.
    var hasNoText = false
    /// How often the app looked at what is on the clipboard.
    private(set) var looks = 0
    private(set) var calls = 0

    var mac: ClaudeLink.Mac {
        ClaudeLink.Mac(claudeApp: { self.hasClaudeApp ? URL(fileURLWithPath: "/Applications/Claude.app") : nil },
                       open: { self.opened.append($0); return self.opens }, openFile: { file, _ in self.openedFiles.append(file) },
                       copy: { self.clipboard = $0 }, copied: { self.looks += 1; return self.hasNoText ? nil : self.clipboard }, call: { self.calls += 1 })
    }
}

/// How a question gets to your own Claude and how its answer comes back: through the Claude app, by
/// hand, or through Claude Code. No real Claude, clipboard or Movies folder is used.
@MainActor
final class ClaudeLinkTests: XCTestCase {
    private var folder: URL!
    private var suite = ""
    private var defaults: UserDefaults!
    private let mac = MadeUpMac()
    private let fm = FileManager.default
    private let code = CodeStandIn()

    private final class CodeStandIn: CutWriting, @unchecked Sendable {
        var isReady = false
        var problem: ClaudeConnector.Problem?
        /// Claude Code can't be interrupted. While this is true, it is still busy.
        var isSlow = false
        private(set) var asked: [String] = []

        func reply(to prompt: String) async throws -> CutReply {
            asked.append(prompt)
            while isSlow { try? await Task.sleep(for: .milliseconds(20)) }
            if let problem { throw problem }
            return try JSONDecoder().decode(CutReply.self, from: Data(#"{"said":"From Claude Code"}"#.utf8))
        }
    }

    override func setUp() async throws {
        folder = try RedTeam.makeTempFolder("claude-link")
        suite = "claude-link-tests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        try? fm.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private var box: URL { folder.appendingPathComponent(".clipo-claude", isDirectory: true) }
    private var question: URL { box.appendingPathComponent("question.json") }

    private func makeLink() -> ClaudeLink {
        let link = ClaudeLink(code: code, mailbox: Mailbox(folder: box), mac: mac.mac, defaults: defaults, extensionFile: folder.appendingPathComponent("Clipo.mcpb"))
        link.look()
        return link
    }

    private func wait(for what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), "waited too long for \(what)")
    }

    // What the extension does, on the other side of the folder.

    private func hello(generation: Int = Mailbox.generation, reading: String = "") throws {
        try fm.createDirectory(at: box, withIntermediateDirectories: true)
        try Data(#"{"generation":\#(generation),"reading":"\#(reading)"}"#.utf8).write(to: box.appendingPathComponent("claude.json"))
    }

    private func waiting() throws -> (ticket: String, question: String) {
        let now = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: question)) as? [String: String])
        return (try XCTUnwrap(now["ticket"]), try XCTUnwrap(now["question"]))
    }

    private func handIn(_ said: String, ticket: String) throws {
        try Data(#"{"ticket":"\#(ticket)","answer":{"shots":[{"line":"p1","layout":"face"}],"said":"\#(said)"}}"#.utf8).write(to: box.appendingPathComponent("answer.json"))
    }

    // MARK: Picking a way

    func testYouPickAWayOnce() throws {
        var link = makeLink()
        XCTAssertNil(link.way, "nothing is picked for you when nothing is there")
        XCTAssertFalse(link.isReady)

        // Copy and paste works right away, with nothing on this Mac.
        link.pick(.paste)
        XCTAssertTrue(link.isReady)
        link = makeLink()
        XCTAssertEqual(link.way, .paste, "it is remembered")
        XCTAssertTrue(link.isReady)

        // Claude Code is only there for someone who set it up. It starts a script, so you always pick it yourself.
        defaults.removePersistentDomain(forName: suite)
        code.isReady = true
        link = makeLink()
        XCTAssertTrue(link.hasCode)
        XCTAssertNil(link.way)
        XCTAssertFalse(link.isReady)
        link.pick(.code)
        XCTAssertTrue(link.isReady)
        XCTAssertEqual(makeLink().way, .code)
        defaults.set("something else", forKey: "claude.way")
        XCTAssertNil(makeLink().way, "a choice that this version doesn't know")
    }

    func testAddingItToTheClaudeApp() throws {
        let link = makeLink()
        XCTAssertFalse(link.hasClaudeApp)
        link.getClaudeApp()
        XCTAssertEqual(mac.opened, [Links.claudeApp])
        link.addExtension()
        XCTAssertNotNil(link.problem, "the Claude app isn't there")
        XCTAssertEqual(mac.openedFiles, [])

        mac.hasClaudeApp = true
        link.addExtension()
        XCTAssertNil(link.problem)
        XCTAssertEqual(mac.openedFiles.map(\.lastPathComponent), ["Clipo.mcpb"])
        XCTAssertEqual(link.way, .app)
        XCTAssertFalse(link.isReady, "you haven't pressed Install in Claude yet")
        try hello()
        link.look()
        XCTAssertTrue(link.isReady, "it sees by itself that Claude has started it")

        // An extension from before it had to be renewed doesn't count, and neither does one without its app.
        try hello(generation: Mailbox.generation + 1)
        link.look()
        XCTAssertFalse(link.isReady)
        try hello()
        mac.hasClaudeApp = false
        link.look()
        XCTAssertFalse(link.isReady)

        // Claude hasn't started it yet, so you say yourself that you added it. That is remembered.
        mac.hasClaudeApp = true
        try fm.removeItem(at: box)
        link.look()
        XCTAssertFalse(link.isReady)
        link.finishAdding()
        XCTAssertTrue(link.isReady)
        XCTAssertTrue(makeLink().isReady)
        defaults.set(Mailbox.generation + 1, forKey: "claude.added")
        XCTAssertFalse(makeLink().isReady, "and it only counts for the extension that you added")

        // `swift run` has no extension inside it.
        let bare = ClaudeLink(code: code, mailbox: Mailbox(folder: box), mac: mac.mac, defaults: defaults, extensionFile: nil)
        bare.addExtension()
        XCTAssertNotNil(bare.problem)
        XCTAssertEqual(mac.openedFiles.count, 1)
    }

    /// Your Claude has the add-on of an earlier version, which can't carry the texts for your videos.
    func testANewVersionNeedsItsNewExtension() async throws {
        let old = Mailbox.generation - 1
        mac.hasClaudeApp = true
        try hello(generation: old)
        defaults.set(old, forKey: "claude.added")
        let link = makeLink()
        XCTAssertEqual(link.way, .app, "you don't have to start from scratch")
        XCTAssertFalse(link.isReady)
        XCTAssertTrue(link.needsNewExtension && link.needsYou)

        // You say that you added it, but it is still the old one that reads the question.
        link.addExtension()
        XCTAssertEqual(mac.openedFiles.count, 1)
        link.finishAdding()
        XCTAssertTrue(link.isReady)
        XCTAssertFalse(link.needsNewExtension)
        let asking = Task { try await link.reply(to: "Shorter") }
        try await wait(for: "the question") { fm.fileExists(atPath: question.path) }
        try hello(generation: old, reading: waiting().ticket)
        guard case .failure(let error) = await asking.result else { return XCTFail("it can't carry every answer") }
        XCTAssertTrue(error.localizedDescription.contains("Add the new one"), error.localizedDescription)
        XCTAssertTrue(link.needsNewExtension)
        XCTAssertFalse(fm.fileExists(atPath: question.path), "and no question is left behind")

        try hello()
        link.look()
        XCTAssertTrue(link.isReady, "the new one says hello by itself")
        XCTAssertFalse(link.needsNewExtension)

        // By hand there is nothing to add.
        try hello(generation: old)
        link.pick(.paste)
        XCTAssertTrue(link.isReady)
        XCTAssertFalse(link.needsNewExtension)
    }

    // MARK: Checking it, and starting from scratch

    func testCheckingTheConnection() async throws {
        let link = makeLink()
        XCTAssertTrue(link.needsYou, "it isn't connected")
        await link.check()
        XCTAssertNil(link.turn, "so there is nothing to check")
        XCTAssertNil(link.problem)

        // Through the Claude app: a real question and a real answer, the way a cut goes.
        mac.hasClaudeApp = true
        try hello()
        link.pick(.app)
        XCTAssertTrue(link.isReady)
        XCTAssertTrue(link.needsYou, "it is set up, but nobody has seen it work")
        let checking = Task { await link.check() }
        try await wait(for: "the question") { fm.fileExists(atPath: question.path) }
        XCTAssertEqual(link.turn?.isCheck, true)
        await link.check()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(mac.opened, [], "the first time, you read what you will see in Claude before you open it")
        XCTAssertEqual(link.turn?.isOpened, false)
        mac.opens = false
        link.openClaude()
        XCTAssertEqual(link.turn?.isOpened, false)
        XCTAssertTrue(link.problem?.contains("didn't open") == true, link.problem ?? "no problem shown")
        mac.opens = true
        link.openClaude()
        XCTAssertEqual(link.turn?.isOpened, true)
        XCTAssertNil(link.problem)
        let (ticket, text) = try waiting()
        XCTAssertEqual(text, CutPrompt.check + CutPrompt.handIn(ticket: ticket), "nothing of yours is in it")
        try hello(reading: ticket)
        try await wait(for: "Claude to start reading") { link.turn?.isYours == false }
        XCTAssertEqual(link.turn?.isCheck, true, "it is still the check, so you can still stop it")
        try Data(#"{"ticket":"\#(ticket)","answer":{"shots":[],"broll":[],"fixes":[],"said":"Got it.\nReady when you are.","rule":"","ask":""}}"#.utf8).write(to: box.appendingPathComponent("answer.json"))
        await checking.value
        XCTAssertEqual(link.greeting, "Got it. Ready when you are.")
        XCTAssertNil(link.turn)
        XCTAssertFalse(link.needsYou)
        let last = try XCTUnwrap(link.lastAnswer)
        XCTAssertLessThan(abs(last.timeIntervalSinceNow), 10)
        XCTAssertEqual(makeLink().lastAnswer, last, "it is remembered")

        // By hand there is nothing that can be broken, and every way remembers its own answer.
        link.pick(.paste)
        XCTAssertNil(link.greeting)
        XCTAssertNil(link.lastAnswer)
        XCTAssertFalse(link.needsYou)
        link.pick(.app)
        XCTAssertEqual(link.lastAnswer, last)
    }

    func testACheckThatDoesntWork() async throws {
        code.isReady = true
        let link = makeLink()
        link.pick(.code)
        await link.check()
        XCTAssertEqual(code.asked, [CutPrompt.check])
        XCTAssertEqual(link.greeting, "From Claude Code")
        XCTAssertFalse(link.needsYou)

        // It worked before, but not now.
        code.problem = .silent("Not signed in")
        await link.check()
        XCTAssertNil(link.greeting)
        XCTAssertTrue(link.problem?.contains("Not signed in") == true, link.problem ?? "no problem shown")
        XCTAssertNil(link.lastAnswer)
        XCTAssertTrue(link.needsYou)
        XCTAssertNil(makeLink().lastAnswer)
        // A cut that Claude can't make says so by itself, and the connection stays as it is.
        code.problem = nil
        await link.check()
        XCTAssertNil(link.problem)
        code.problem = .claude("Your limit is reached")
        guard case .failure = await Task(operation: { try await link.reply(to: "Shorter") }).result else { return XCTFail("it can't work") }
        XCTAssertFalse(link.needsYou)
        code.problem = nil

        // You stop it. What still comes in after that isn't used.
        link.startOver()
        link.pick(.code)
        code.isSlow = true
        let stopped = Task { await link.check() }
        try await wait(for: "the question") { link.turn != nil && code.asked.last == CutPrompt.check }
        link.stop()
        XCTAssertNil(link.turn)
        code.isSlow = false
        await stopped.value
        XCTAssertNil(link.greeting)
        XCTAssertNil(link.lastAnswer)
        XCTAssertNil(link.problem)

        // You ask for a cut while it is still checking. The cut goes first.
        code.isSlow = true
        let checking = Task { await link.check() }
        try await wait(for: "the check") { link.turn?.isCheck == true }
        let cutting = Task { try await link.reply(to: "Shorter") }
        try await wait(for: "the cut") { link.turn?.isCheck == false && code.asked.last == "Shorter" }
        code.isSlow = false
        await checking.value
        let cut = try await cutting.value
        XCTAssertEqual(cut.said, "From Claude Code")
        XCTAssertNil(link.greeting)
        XCTAssertNotNil(link.lastAnswer)
    }

    func testStartingFromScratch() async throws {
        code.isReady = true
        mac.hasClaudeApp = true
        try hello()
        let link = makeLink()
        XCTAssertEqual(link.way, .app, "the Claude app has it already")
        link.finishAdding()
        let asking = Task { try await link.reply(to: "Shorter") }
        try await wait(for: "the question") { fm.fileExists(atPath: question.path) }
        try handIn("Shorter now", ticket: waiting().ticket)
        _ = try await asking.value
        XCTAssertFalse(link.needsYou)

        link.startOver()
        XCTAssertNil(link.way, "nothing is picked for you, also when something is there")
        XCTAssertNil(link.lastAnswer)
        XCTAssertFalse(link.isReady)
        XCTAssertFalse(link.hasExtension, "you add it again, the way someone new does")
        XCTAssertTrue(link.hasCode)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: box.path), [])
        let again = makeLink()
        XCTAssertNil(again.way, "it stays that way until you pick one")

        // The extension was still in Claude, and Claude starts it again.
        try hello()
        again.look()
        XCTAssertNil(again.way)
        XCTAssertTrue(again.hasExtension)
        again.pick(.app)
        XCTAssertTrue(again.isReady)
        XCTAssertTrue(again.isFirstTime)
        again.pick(.code)
        XCTAssertTrue(again.isReady, "and what you had is still there")
    }

    // MARK: Through the Claude app

    func testThroughTheClaudeApp() async throws {
        mac.hasClaudeApp = true
        try hello()
        let link = makeLink()
        XCTAssertEqual(link.way, .app)
        XCTAssertTrue(link.isFirstTime)
        XCTAssertFalse(fm.fileExists(atPath: question.path), "nothing waits before you ask")

        let asking = Task { try await link.reply(to: "Make it shorter") }
        try await wait(for: "the question") { fm.fileExists(atPath: question.path) }
        link.openClaude()
        let (ticket, text) = try waiting()
        XCTAssertTrue(text.hasPrefix("Make it shorter"))
        XCTAssertTrue(text.contains("hand_in_answer") && text.contains(ticket), text)
        XCTAssertEqual(try RedTeam.permissions(question), 0o600, "only you can open it")
        XCTAssertEqual(try RedTeam.permissions(box), 0o700)
        let link1 = try XCTUnwrap(mac.opened.first)
        XCTAssertEqual(link1.scheme, "claude")
        XCTAssertFalse(link1.absoluteString.contains("shorter"), "your words aren't in the link")
        XCTAssertEqual(link1, Links.newChat(link.line, inApp: true), "you see the same line here, so you can compare them")
        XCTAssertTrue(link.line.hasSuffix("Use only Clipo's own two tools."), link.line)
        XCTAssertEqual(link.turn?.isYours, true)

        try hello(reading: ticket)
        try await wait(for: "Claude to read it") { link.turn?.isYours == false }
        try handIn("An older one", ticket: "00000000")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNotNil(link.turn, "an answer to another question isn't used")
        try handIn("Shorter now", ticket: ticket)
        let reply = try await asking.value
        XCTAssertEqual(reply.said, "Shorter now")
        XCTAssertEqual(reply.shots.map(\.shot.line), ["p1"])
        XCTAssertNil(link.turn)
        XCTAssertEqual(mac.calls, 1)
        XCTAssertFalse(link.isFirstTime)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: box.path), ["claude.json"], "your words don't stay behind")

        // You have seen it once, so from now on Claude opens by itself.
        let next = Task { try await link.reply(to: "Calmer") }
        try await wait(for: "the next question") { mac.opened.count == 2 }
        XCTAssertEqual(link.turn?.isOpened, true)
        link.stop()
        if case .success = await next.result { XCTFail("it was stopped") }
    }

    func testStopTakesTheQuestionBack() async throws {
        mac.hasClaudeApp = true
        try hello()
        let link = makeLink()
        let first = Task { try await link.reply(to: "First") }
        try await wait(for: "the first question") { fm.fileExists(atPath: question.path) }
        let old = try waiting().ticket
        first.cancel()
        link.stop()
        XCTAssertFalse(fm.fileExists(atPath: question.path))
        XCTAssertNil(link.turn)

        // You ask again before the first one has noticed that it was stopped.
        let second = Task { try await link.reply(to: "Second") }
        try await wait(for: "the second question") { fm.fileExists(atPath: question.path) }
        if case .success = await first.result { XCTFail("the first one was stopped") }
        let now = try waiting()
        XCTAssertNotEqual(now.ticket, old)
        XCTAssertTrue(now.question.hasPrefix("Second"), "and stopping the first one left it alone")
        try handIn("To the first", ticket: old)
        try await Task.sleep(for: .milliseconds(600))
        try handIn("To the second", ticket: now.ticket)
        let reply = try await second.value
        XCTAssertEqual(reply.said, "To the second")
    }

    func testWhatCantBeUsedFromTheFolder() async throws {
        mac.hasClaudeApp = true
        try hello()
        let link = makeLink()
        func ask(_ answer: () throws -> Void) async throws -> String {
            let asking = Task { try await link.reply(to: "Shorter") }
            try await wait(for: "the question") { fm.fileExists(atPath: question.path) }
            try answer()
            guard case .failure(let error) = await asking.result else { return "it was used" }
            XCTAssertNil(link.turn)
            XCTAssertFalse(fm.fileExists(atPath: question.path))
            return error.localizedDescription
        }
        let answer = box.appendingPathComponent("answer.json"), other = folder.appendingPathComponent("other.json")
        let nonsense = try await ask { try Data("nonsense".utf8).write(to: answer) }
        XCTAssertTrue(nonsense.contains("try again"), nonsense)
        // A link could point at any file, so it isn't followed, and what it points to stays.
        try Data(#"{"ticket":"x","answer":{}}"#.utf8).write(to: other)
        let linked = try await ask { try fm.createSymbolicLink(at: answer, withDestinationURL: other) }
        XCTAssertTrue(linked.contains("try again"), linked)
        XCTAssertTrue(fm.fileExists(atPath: other.path))
        let tooBig = try await ask { try Data(count: JSONFileLimit.smallFileBytes + 1).write(to: answer) }
        XCTAssertTrue(tooBig.contains("try again"), tooBig)

        // It worked once, but now the Claude app doesn't open.
        let good = Task { try await link.reply(to: "Shorter") }
        try await wait(for: "the question") { fm.fileExists(atPath: question.path) }
        try handIn("Shorter now", ticket: waiting().ticket)
        _ = try await good.value
        mac.opens = false
        let asking = Task { try await link.reply(to: "Shorter") }
        guard case .failure(let error) = await asking.result else { return XCTFail("nobody was asked") }
        XCTAssertTrue(error.localizedDescription.contains("didn't open"), error.localizedDescription)
        XCTAssertFalse(fm.fileExists(atPath: question.path), "and no question is left behind")
    }

    func testTheFolderIsNeverALink() async throws {
        let elsewhere = folder.appendingPathComponent("elsewhere", isDirectory: true)
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let mine = elsewhere.appendingPathComponent("question.json")
        try Data("mine".utf8).write(to: mine)
        try fm.createSymbolicLink(at: box, withDestinationURL: elsewhere)
        XCTAssertThrowsError(try Mailbox(folder: box).leave("Hello", ticket: "1"))
        Mailbox(folder: box).clear()
        XCTAssertEqual(fm.contents(atPath: mine.path), Data("mine".utf8), "nothing in it is changed or deleted")
    }

    func testWhatWasStillWaitingAfterACrashIsCleared() throws {
        try hello()
        let mailbox = Mailbox(folder: box)
        try mailbox.leave("Your words", ticket: "1")
        try handIn("An answer", ticket: "1")
        mailbox.clear()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: box.path), ["claude.json"])
        let launch = try source("Sources/CaptureOnly/App/CaptureOnlyApp.swift")
        XCTAssertTrue(launch.contains("Mailbox().clear()"), "at every launch")
        XCTAssertTrue(launch.contains("applicationWillTerminate(_ notification: Notification) { studio.directing.stopAsking() }"), "and when you quit")
    }

    // MARK: By hand

    func testCopyAndPaste() async throws {
        let link = makeLink()
        link.copyQuestion()
        link.paste("nothing is being asked")
        XCTAssertEqual(mac.clipboard, "")
        XCTAssertNil(link.problem)

        link.pick(.paste)
        let asking = Task { try await link.reply(to: "Make it shorter") }
        try await wait(for: "the question") { link.turn != nil }
        XCTAssertEqual(mac.clipboard, "", "it is only copied when you press the button")
        XCTAssertEqual(mac.opened, [])
        XCTAssertEqual(link.turn?.isCopied, false)
        link.copyQuestion()
        XCTAssertEqual(link.turn?.isCopied, true, "now the answer is what comes next")
        XCTAssertTrue(mac.clipboard.hasPrefix("Make it shorter"))
        XCTAssertTrue(mac.clipboard.contains(CutPrompt.schema), "without the extension, Claude has to be told what an answer looks like")
        XCTAssertEqual(mac.opened.map(\.scheme), ["https"], "without the Claude app it opens in the browser")
        XCTAssertTrue(link.line.hasSuffix("You don't need any tools."), link.line)
        XCTAssertFalse(fm.fileExists(atPath: box.path), "no folder is needed")
        let ticket = try XCTUnwrap(mac.clipboard.components(separatedBy: "\"ticket\": \"").last?.prefix(8)).lowercased()

        XCTAssertEqual(mac.looks, 0, "it only looks at what you copied when you press the button")
        mac.hasNoText = true
        link.pasteAnswer()
        XCTAssertTrue(link.problem?.contains("nothing to paste") == true, link.problem ?? "no problem shown")
        mac.hasNoText = false
        link.pasteAnswer()
        XCTAssertEqual(mac.looks, 2)
        XCTAssertTrue(link.problem?.contains("no answer") == true, "you were too quick, and pasted the question itself")
        link.paste("I couldn't do it, sorry.")
        XCTAssertTrue(link.problem?.contains("no answer") == true, link.problem ?? "no problem shown")
        link.paste(#"{"ticket":"00000000","shots":[]}"#)
        XCTAssertTrue(link.problem?.contains("earlier question") == true, link.problem ?? "no problem shown")
        XCTAssertNotNil(link.turn, "you can try again")
        link.paste("Here you go:\n```json\n{\"ticket\": \"\(ticket)\", \"shots\": [{\"line\": \"p1\", \"layout\": \"face\"}], \"said\": \"Shorter\"}\n```\nEnjoy!")
        let reply = try await asking.value
        XCTAssertEqual(reply.said, "Shorter")
        XCTAssertNil(link.problem)
        XCTAssertNil(link.turn)

        let stopped = Task { try await link.reply(to: "Again") }
        try await wait(for: "the next question") { link.turn != nil }
        link.stop()
        if case .success = await stopped.result { XCTFail("it was stopped") }

        mac.hasClaudeApp = true
        link.look()
        link.openClaude()
        XCTAssertEqual(mac.opened.last?.scheme, "claude", "with the Claude app it opens there")
    }

    func testWhatYouCanPaste() throws {
        func said(_ text: String) throws -> String { try PastedAnswer.read(text, ticket: "abc12345").said }
        XCTAssertEqual(try said(#"{"ticket":"abc12345","shots":[],"said":"Plain"}"#), "Plain")
        XCTAssertEqual(try said("  \n{\"shots\": [], \"said\": \"No ticket\"}\n"), "No ticket")
        XCTAssertEqual(try said("Sure {really}.\n```json\n{\"shorts\":[],\"said\":\"In a block\"}\n```\nAnything else?"), "In a block")
        XCTAssertEqual(try said("```\n{\"shots\":[],\"said\":\"First try\"}\n```\nBetter:\n```\n{\"broll\":[],\"said\":\"Second try\"}\n```"), "Second try")
        XCTAssertEqual(try said("{\"shots\":[{\"line\":\"p1\",},],\"said\":\"A comma too many\",}"), "A comma too many")
        // This looser way of writing knows numbers that a video can't have. They are checked like everything else.
        let odd = try PastedAnswer.read(#"{"shots":[{"line":"p1","speed":Infinity},{"line":"p2","speed":NaN},{"line":"p3","speed":-9}]}"#, ticket: "").shots.map(\.shot)
        let lines = ["p1", "p2", "p3"].map { TakeLine(id: $0, start: 0, end: 2, words: [SpokenWord(text: "Hi", start: 0, end: 1)], clicks: []) }
        XCTAssertEqual(CutCheck.shots(odd, lines: lines).map(\.speed), [1, 1, Shot.speedRange.lowerBound])
        for text in ["", "{}", "}{", "Just words", "[1, 2]", #"{"answer":42}"#, "```", "```json\n{\"shots\":[", String(repeating: "{", count: 100_000)] {
            XCTAssertThrowsError(try said(text), text.prefix(30).description)
        }
        XCTAssertThrowsError(try said(#"{"shots":[],"said":""# + String(repeating: "x", count: 2_000_000) + "\"}"), "far too long to be right")
    }

    // MARK: What both sides agree on

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testTheExtensionAndTheAppAgree() throws {
        let server = try source("claude-extension/server.js"), manifest = try source("claude-extension/manifest.json")
        XCTAssertTrue(server.contains("const GENERATION = \(Mailbox.generation)\n"))
        XCTAssertTrue(server.contains("path.join(os.homedir(), 'Movies', '\(Mailbox().folder.lastPathComponent)')"))
        XCTAssertEqual(Mailbox().folder.deletingLastPathComponent().path, RecordingFiles.movies.path)
        let about = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? [String: Any])
        XCTAssertEqual(about["display_name"] as? String, Brand.name)
        XCTAssertEqual((about["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }, ["read_question", "hand_in_answer"])
        XCTAssertTrue(CutPrompt.handIn(ticket: "1").contains("hand_in_answer"))
        let theirs = try JSONSerialization.jsonObject(with: Data(source("claude-extension/answer-schema.json").utf8)) as? NSDictionary
        let ours = try JSONSerialization.jsonObject(with: Data(CutPrompt.schema.utf8)) as? NSDictionary
        XCTAssertNotNil(ours)
        XCTAssertEqual(theirs, ours, "Claude is told the same about an answer either way")
        for word in ["require('node:http", "require('node:net", "require('node:child_process", "fetch(", "eval("] { XCTAssertFalse(server.contains(word), word) }
    }

    func testTheOnlyAddresses() {
        XCTAssertEqual(Links.claudeApp.absoluteString, "https://claude.com/download")
        XCTAssertEqual(Links.newChat("Read it & go + on?", inApp: true).absoluteString, "claude://claude.ai/new?q=Read%20it%20%26%20go%20+%20on?")
        XCTAssertEqual(Links.newChat("Hello", inApp: false).absoluteString, "https://claude.ai/new?q=Hello")
    }
}
