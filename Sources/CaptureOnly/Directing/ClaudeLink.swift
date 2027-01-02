import Foundation
import Observation

/// Leads to your own Claude. This app has no internet access and no Claude of its own, so every
/// question goes through a Claude that you use yourself. You pick the way once.
@MainActor
@Observable
final class ClaudeLink {
    enum Way: String, CaseIterable {
        /// The Claude app on this Mac, with the small add-on from claude-extension/ in it. You press
        /// Return there, and the answer comes in here by itself. Claude calls such an add-on an extension.
        case app
        /// You take the question to Claude and bring the answer back. It works with every Claude, also
        /// in a browser, and there is nothing to install.
        case paste
        /// Claude Code, with the script from scripts/connect-claude.sh. It is only offered to someone
        /// who has put that script there, and never in the copy that is made for other people.
        case code
    }

    /// Who has to do something now.
    struct Turn {
        var isYours: Bool
        /// This question only checks the connection.
        var isCheck = false
        /// You have taken the question with you, so the answer is what comes next.
        var isCopied = false
        /// Claude is open for this question. The first time, you read here what you will see there before you open it.
        var isOpened = false
        var since = Date()
    }

    enum Problem: LocalizedError {
        case noClaudeApp, noExtension, olderExtension

        var errorDescription: String? {
            switch self {
            case .noClaudeApp: "The Claude app didn't open. Check that it is on this Mac, or use copy and paste."
            case .noExtension: "This copy of \(Brand.name) came without its add-on for Claude. Use copy and paste."
            case .olderExtension: "Claude still uses the add-on of an earlier \(Brand.name). Add the new one in Settings, then ask again."
            }
        }
    }

    /// What this needs from the Mac. Tests bring their own.
    @MainActor
    struct Mac {
        /// Where the Claude app is, or nil when it isn't on this Mac.
        var claudeApp: () -> URL?
        /// Opens a link in the app that it is for.
        var open: (URL) -> Bool
        var openFile: (_ file: URL, _ app: URL) -> Void
        var copy: (String) -> Void
        /// What you copied last. The app only looks at it when you press the button for it.
        var copied: () -> String?
        /// Lets you know that the answer is in when you are in another app.
        var call: () -> Void
    }

    /// nil until you have picked one.
    private(set) var way: Way?
    private(set) var isReady = false
    private(set) var hasClaudeApp = false
    private(set) var hasExtension = false
    /// Claude only has the add-on of an earlier version, which can't carry everything that this one asks for.
    private(set) var hasOlderExtension = false
    private(set) var hasCode = false
    /// nil while there is no question out.
    private(set) var turn: Turn?
    /// Why your last step didn't work, in plain words.
    private(set) var problem: String?
    /// When Claude last answered, the way you use now.
    private(set) var lastAnswer: Date?
    /// What Claude said when you just checked the connection.
    private(set) var greeting: String?
    /// The Claude app asks you a few things the first time.
    var isFirstTime: Bool { lastAnswer == nil }
    /// It isn't connected, or nobody has seen it work yet. With copy and paste there is nothing that can be broken.
    var needsYou: Bool { !isReady || way != .paste && lastAnswer == nil }
    /// It was connected, and this version of the app came with a new add-on that you still have to add.
    var needsNewExtension: Bool { way == .app && hasOlderExtension }

    /// The question that is out. An answer to an earlier one is never used.
    @ObservationIgnored private var ticket: String?
    @ObservationIgnored private var toPaste: (question: String, hand: AsyncStream<CutReply>.Continuation)?
    @ObservationIgnored private let code: any CutWriting
    @ObservationIgnored private let mailbox: Mailbox
    @ObservationIgnored private let mac: Mac
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let extensionFile: URL?
    private static let wayKey = "claude.way", addedKey = "claude.added"
    private static func answeredKey(_ way: Way) -> String { "claude.answered.\(way.rawValue)" }

    init(code: any CutWriting = ClaudeConnector(), mailbox: Mailbox = Mailbox(), mac: Mac = .real, defaults: UserDefaults = .standard,
         extensionFile: URL? = Bundle.main.url(forResource: Brand.name, withExtension: "mcpb")) {
        self.code = code
        self.mailbox = mailbox
        self.mac = mac
        self.defaults = defaults
        self.extensionFile = extensionFile
    }

    // MARK: - Picking a way

    /// Looks again at what is there. You may have just added the extension in the Claude app.
    func look() {
        hasClaudeApp = mac.claudeApp() != nil
        // The extension only says hello when the Claude app starts it, and that can be later than when you added it. So your word counts too.
        let added = [mailbox.hello?.generation ?? 0, defaults.integer(forKey: Self.addedKey)]
        hasExtension = hasClaudeApp && added.contains(Mailbox.generation)
        hasOlderExtension = hasClaudeApp && !hasExtension && added.contains { (1..<Mailbox.generation).contains($0) }
        hasCode = code.isReady
        // Until you pick one, it uses the Claude app when that is set up. After you started from scratch, it waits for you.
        // It never picks Claude Code by itself, because that way starts a script.
        let picked = defaults.string(forKey: Self.wayKey)
        way = picked.flatMap(Way.init) ?? (picked != "" && (hasExtension || hasOlderExtension) ? .app : nil)
        lastAnswer = way.flatMap { defaults.object(forKey: Self.answeredKey($0)) as? Date }
        isReady = switch way {
        case .app: hasExtension
        case .paste: true
        case .code: hasCode
        case nil: false
        }
    }

    func pick(_ way: Way) {
        (problem, greeting) = (nil, nil)
        defaults.set(way.rawValue, forKey: Self.wayKey)
        look()
    }

    /// Forgets which Claude you use and that it ever answered, so you connect it the way someone new does.
    /// In Claude itself nothing changes.
    func startOver() {
        stop()
        (problem, greeting) = (nil, nil)
        for key in Way.allCases.map(Self.answeredKey) + [Self.addedKey] { defaults.removeObject(forKey: key) }
        defaults.set("", forKey: Self.wayKey)
        mailbox.forget()
        look()
    }

    /// Opens the extension in the Claude app, which then asks if you want it.
    func addExtension() {
        pick(.app)
        guard let extensionFile else { return problem = Problem.noExtension.localizedDescription }
        guard let app = mac.claudeApp() else { return problem = Problem.noClaudeApp.localizedDescription }
        mac.openFile(extensionFile, app)
    }

    /// You say that you pressed Install in Claude.
    func finishAdding() {
        defaults.set(Mailbox.generation, forKey: Self.addedKey)
        look()
    }

    /// Goes to the page where you get the Claude app.
    func getClaudeApp() { _ = mac.open(Links.claudeApp) }

    // MARK: - Asking

    /// Asks Claude the way you picked. It waits for the answer for as long as you do.
    func reply(to question: String) async throws -> CutReply { try await ask(question, isCheck: false) }

    /// Asks one small question the way a cut is asked for, so you see whether your Claude answers. Nothing of yours is in it.
    func check() async {
        look()
        guard let way, isReady, turn == nil else { return }
        greeting = nil
        do {
            greeting = CutCheck.plain(try await ask(CutPrompt.check, isCheck: true).said, limit: 200)
        } catch is CancellationError {
            // You stopped it, or asked for a cut.
        } catch {
            problem = error.localizedDescription
            // It worked once, but it doesn't now.
            defaults.removeObject(forKey: Self.answeredKey(way))
            look()
        }
    }

    private func ask(_ question: String, isCheck: Bool) async throws -> CutReply {
        stop()
        guard let way else { throw ClaudeConnector.Problem.notConnected }
        let ticket = String(UUID().uuidString.prefix(8)).lowercased()
        (self.ticket, turn, problem) = (ticket, Turn(isYours: way != .code, isCheck: isCheck), nil)
        defer { if self.ticket == ticket { stop() } }
        let reply: CutReply
        do {
            reply = switch way {
            case .app: try await throughTheApp(question, ticket)
            case .paste: try await byHand(question, ticket)
            case .code: try await code.reply(to: question)
            }
        } catch {
            throw self.ticket == ticket ? error : CancellationError()
        }
        // Claude Code can't be interrupted, so it can still answer after you stopped it.
        guard self.ticket == ticket else { throw CancellationError() }
        lastAnswer = Date()
        defaults.set(lastAnswer, forKey: Self.answeredKey(way))
        return reply
    }

    /// Takes the question back, so your words don't stay behind.
    func stop() {
        guard ticket != nil else { return }
        mailbox.clear()
        toPaste?.hand.finish()
        (ticket, toPaste, turn, problem) = (nil, nil, nil, nil)
    }

    private func throughTheApp(_ question: String, _ ticket: String) async throws -> CutReply {
        try mailbox.leave(question + CutPrompt.handIn(ticket: ticket), ticket: ticket)
        // The first time, Claude would cover the words here that say what you will see in it. So then you open it yourself.
        guard isFirstTime || openClaude() else { throw Problem.noClaudeApp }
        // macOS slows down an app that you aren't looking at. The Mac itself may still go to sleep.
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Waiting for Claude")
        defer { ProcessInfo.processInfo.endActivity(awake) }
        while self.ticket == ticket {
            if turn?.isYours == true, let hello = mailbox.hello, hello.reading == ticket {
                // You said that you added the new one, but this is still the one from before.
                guard hello.generation >= Mailbox.generation else {
                    defaults.removeObject(forKey: Self.addedKey)
                    look()
                    throw Problem.olderExtension
                }
                turn?.isYours = false
                turn?.since = Date()
            }
            if let reply = try mailbox.answer(to: ticket) {
                mac.call()
                return reply
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw CancellationError()
    }

    private func byHand(_ question: String, _ ticket: String) async throws -> CutReply {
        let (answers, hand) = AsyncStream.makeStream(of: CutReply.self)
        toPaste = (question + CutPrompt.writeOut(ticket: ticket), hand)
        for await reply in answers { return reply }
        throw CancellationError()
    }

    /// The line that is filled in for you in Claude. You see it here as well, so you can compare them. It only asks for an
    /// answer. Whatever is in the question, it is no reason to use anything else that your Claude can reach.
    var line: String {
        way == .app
            ? "\(Brand.name) has a question for you. Please read it and hand your answer back to \(Brand.name). Use only \(Brand.name)'s own two tools."
            : "This is a question from \(Brand.name), about a video. Please answer it in the way it describes. You don't need any tools."
    }

    /// Opens a new chat in Claude with that line in it. Sending it is up to you.
    @discardableResult
    func openClaude() -> Bool {
        let isOpened = mac.open(Links.newChat(line, inApp: way == .app || hasClaudeApp))
        turn?.isOpened = isOpened
        if way == .app { problem = isOpened ? nil : Problem.noClaudeApp.localizedDescription }
        return isOpened
    }

    /// Puts the question on the clipboard and opens Claude, so all you do there is paste it.
    func copyQuestion() {
        guard let toPaste else { return }
        mac.copy(toPaste.question)
        turn?.isCopied = true
        openClaude()
    }

    /// The button for it, for when you don't use Command and V. macOS can ask you if the app may do this.
    func pasteAnswer() {
        guard let text = mac.copied() else { return problem = PastedAnswer.Problem.nothing.localizedDescription }
        paste(text)
    }

    /// Takes the answer that you copied in Claude. When it can't be used you hear why, and can try again.
    func paste(_ text: String) {
        guard let toPaste, let ticket else { return }
        do {
            toPaste.hand.yield(try PastedAnswer.read(text, ticket: ticket))
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Finds Claude's answer in what you pasted: the answer by itself, or a whole message with words around it.
enum PastedAnswer {
    enum Problem: LocalizedError {
        case nothing, noAnswer, old

        var errorDescription: String? {
            switch self {
            case .nothing: "There is nothing to paste yet. In Claude, copy the whole answer, then come back here. If macOS asks whether \(Brand.name) may paste, allow it."
            case .noAnswer: "There is no answer to this question in what you pasted. In Claude, copy the whole answer, then paste it here."
            case .old: "That is the answer to an earlier question. In Claude, copy the newest one, then paste it here."
            }
        }
    }

    private struct Answer: Decodable {
        var ticket: String?
        var reply: CutReply

        private enum Keys: String, CodingKey { case ticket, shots, broll, shorts, post }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            guard [Keys.shots, .broll, .shorts, .post].contains(where: c.contains) else { throw Problem.noAnswer }
            ticket = try? c.decode(String.self, forKey: .ticket)
            reply = try CutReply(from: decoder)
        }
    }

    static func read(_ text: String, ticket: String) throws -> CutReply {
        guard text.utf8.count < 2_000_000 else { throw Problem.noAnswer }
        let decoder = JSONDecoder()
        // Claude types this one out by itself, so a comma too many is fine.
        decoder.allowsJSON5 = true
        var isOld = false
        for piece in pieces(of: text) {
            guard let answer = try? decoder.decode(Answer.self, from: Data(piece.utf8)) else { continue }
            if answer.ticket == nil || answer.ticket == ticket { return answer.reply }
            isOld = true
        }
        throw isOld ? Problem.old : Problem.noAnswer
    }

    /// What is in the code blocks, the last one first, and then all of it. Each from its first { to its last }.
    private static func pieces(of text: String) -> [Substring] {
        let blocks = text.components(separatedBy: "```").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        return (blocks.reversed() + [text]).compactMap { part in
            guard let first = part.firstIndex(of: "{"), let last = part.lastIndex(of: "}"), first < last else { return nil }
            return part[first...last]
        }
    }
}
