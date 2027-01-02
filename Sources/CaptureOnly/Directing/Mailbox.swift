import Foundation

/// The small folder between this app and the Claude app. The add-on in claude-extension/ is on
/// the other side of it. Only you can open the folder, a question is only in it while you wait for
/// the answer, and both are deleted as soon as the answer is in.
struct Mailbox: Sendable {
    /// The same number as in claude-extension/server.js. It goes up when both sides have to be renewed together.
    static let generation = 2

    /// What the add-on writes down when the Claude app starts it.
    struct Hello: Decodable {
        var generation: Int
        /// The ticket of the question that Claude read last.
        var reading: String
    }

    let folder: URL

    /// It is in Movies because the app may already be there, so this needs no new permission.
    init(folder: URL = RecordingFiles.movies.appendingPathComponent(".clipo-claude", isDirectory: true)) { self.folder = folder }

    private var question: URL { folder.appendingPathComponent("question.json") }
    private var answer: URL { folder.appendingPathComponent("answer.json") }
    private var sign: URL { folder.appendingPathComponent("claude.json") }

    var hello: Hello? { (try? JSONFileLimit.read(sign, limit: 10_000)).flatMap { try? JSONDecoder().decode(Hello.self, from: $0) } }

    func leave(_ text: String, ticket: String) throws {
        struct Question: Encodable { var ticket: String, question: String }
        try RecordingFiles.prepareRecordingsFolder(at: folder)
        clear()
        try RecordingFiles.writeSafely(JSONEncoder().encode(Question(ticket: ticket, question: text)), to: question)
    }

    /// Claude's answer to this question, or nil while there is none. It is checked before it is used (see `CutCheck`).
    func answer(to ticket: String) throws -> CutReply? {
        struct Answer: Decodable { var ticket: String, answer: CutReply }
        guard FileManager.default.fileExists(atPath: answer.path) else { return nil }
        guard let data = try? JSONFileLimit.read(answer, limit: JSONFileLimit.smallFileBytes), let found = try? JSONDecoder().decode(Answer.self, from: data) else {
            throw ClaudeConnector.Problem.noAnswer
        }
        return found.ticket == ticket ? found.answer : nil
    }

    func clear() { remove([question, answer]) }

    /// Also forgets that the add-on was there. It says hello again the next time that the Claude app starts it.
    func forget() { remove([question, answer, sign]) }

    private func remove(_ files: [URL]) {
        guard !RecordingFiles.isSymbolicLink(folder) else { return }
        for file in files { try? FileManager.default.removeItem(at: file) }
    }
}
