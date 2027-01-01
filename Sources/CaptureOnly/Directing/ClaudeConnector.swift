import Foundation

/// Asks Claude for a cut. A protocol so tests never need Claude.
protocol CutWriting: Sendable {
    var isReady: Bool { get }
    func reply(to prompt: String) async throws -> CutReply
}

/// Talks to Claude Code, which you installed and signed in to yourself.
///
/// The app stays in the App Sandbox and has no internet access. It can't start other
/// programs. The one thing macOS lets it do is run a script that you put, yourself, in
/// ~/Library/Application Scripts/com.benvermeulen.CaptureOnly. The app can read that folder but
/// never write to it. scripts/connect-claude.sh puts a short script there, and that script only
/// passes text to Claude Code with all of its tools switched off.
///
/// The copy for other people is built without any of this, so it can't run a script at all.
struct ClaudeConnector: CutWriting {
    static let deskPrefix = "ask-claude-"

    enum Problem: LocalizedError {
        case notConnected, noAnswer, silent(String), claude(String)

        var errorDescription: String? {
            switch self {
            case .notConnected: "Claude isn't connected yet."
            case .silent(let why):
                "Claude Code didn't answer. Open Terminal, type claude, check that you are signed in, then try again."
                    + (why.isEmpty ? "" : " The reason it gave: \(why)")
            case .noAnswer: "Claude's answer didn't come through properly. Nothing was changed, so try again."
            case .claude(let message): "Claude couldn't do it: \(message)"
            }
        }
    }

    /// Reads the envelope that `claude -p --output-format json` prints.
    static func decode(_ data: Data) throws -> CutReply {
        struct Envelope: Decodable {
            var is_error: Bool?
            var result: String?
            var structured_output: CutReply?
        }
        guard data.count < 2_000_000, let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { throw Problem.noAnswer }
        if envelope.is_error == true {
            throw Problem.claude(CutCheck.plain(envelope.result ?? "unknown reason", limit: 200))
        }
        guard let reply = envelope.structured_output else { throw Problem.noAnswer }
        return reply
    }
}

#if FOR_SHARING
extension ClaudeConnector {
    var isReady: Bool { false }
    func reply(to prompt: String) async throws -> CutReply { throw Problem.notConnected }
}
#else
extension ClaudeConnector {
    static let scriptName = "ask-claude.sh"

    static var scriptURL: URL? {
        try? FileManager.default.url(for: .applicationScriptsDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent(scriptName)
    }

    var isReady: Bool {
        guard let url = Self.scriptURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func reply(to prompt: String) async throws -> CutReply {
        guard isReady, let url = Self.scriptURL else { throw Problem.notConnected }
        let awake = StayAwake("Waiting for Claude")
        defer { withExtendedLifetime(awake) {} }
        return try Self.decode(await Self.run(url, input: Data(prompt.utf8), arguments: [CutPrompt.schema]))
    }

    /// Runs the script with `input` as its text and returns what it printed.
    ///
    /// The text goes through small files instead of pipes, so nothing can block or be cut off.
    /// They sit in the app's own private folder, only you can read them, and they are deleted as
    /// soon as the answer is in, or else the next time the app starts.
    static func run(_ script: URL, input: Data, arguments: [String]) async throws -> Data {
        let fm = FileManager.default
        let desk = fm.temporaryDirectory.appendingPathComponent(deskPrefix + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: desk, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: desk) }
        let question = desk.appendingPathComponent("question"), answer = desk.appendingPathComponent("answer"), trouble = desk.appendingPathComponent("trouble")
        for (file, contents) in [(question, input), (answer, Data()), (trouble, Data())] {
            guard fm.createFile(atPath: file.path, contents: contents, attributes: [.posixPermissions: 0o600]) else { throw Problem.noAnswer }
        }
        let task = try NSUserUnixTask(url: script)
        let handles = try [FileHandle(forReadingFrom: question), FileHandle(forWritingTo: answer), FileHandle(forWritingTo: trouble)]
        defer { for handle in handles { try? handle.close() } }
        task.standardInput = handles[0]
        task.standardOutput = handles[1]
        task.standardError = handles[2]
        // Claude Code explains its own errors on its normal output and then fails, so a failure
        // here is not the end: the answer says more.
        var failure = ""
        do { try await task.execute(withArguments: arguments) } catch { failure = error.localizedDescription }
        let said = try Data(contentsOf: answer)
        guard said.isEmpty else { return said }
        let complaint = String(decoding: try Data(contentsOf: trouble).suffix(2000), as: UTF8.self).split(whereSeparator: \.isNewline).last
        throw Problem.silent(CutCheck.plain(complaint.map(String.init) ?? failure, limit: 200))
    }
}
#endif
