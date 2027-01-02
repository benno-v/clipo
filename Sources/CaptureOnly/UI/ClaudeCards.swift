import SwiftUI

// Everything about connecting is in Settings. These are the small pieces of it in the rooms.

extension ClaudeLink.Way {
    var name: String {
        switch self {
        case .app: "Through the Claude app"
        case .paste: "By copy and paste"
        case .code: "Through Claude Code"
        }
    }

    var about: String {
        switch self {
        case .app: "You press Return there, and the answer comes in here by itself. Every question is a normal chat in your Claude."
        case .paste: "You take each question to Claude yourself, and bring the answer back."
        case .code: "It is set up on this Mac, with Terminal. The answer comes in here by itself."
        }
    }
}

/// Shown in the Directing room until your Claude is connected.
struct ConnectFirst: View {
    let claude: ClaudeLink
    let connect: () -> Void

    var body: some View {
        let isNew = claude.needsNewExtension
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text(isNew ? "Add \(Brand.name) to Claude once more" : "Connect your Claude first").font(.system(size: 17, weight: .semibold))
                Text(isNew ? "This \(Brand.name) came with a new add-on for Claude. It takes two steps." : "It makes your cuts and writes your texts. You do this once.").words(Theme.soft)
            }
            Button(isNew ? "Show me the steps" : "Connect your Claude", action: connect).buttonStyle(CommandButton())
        }
    }
}

/// A line in the Projects room while your Claude needs something from you.
struct ClaudeLine: View {
    let claude: ClaudeLink
    let settings: () -> Void

    var body: some View {
        if claude.needsYou {
            HStack(spacing: 10) {
                Circle().fill(Theme.amber).frame(width: 7, height: 7).frame(width: 17)
                Text(words).lineLimit(1)
                Spacer(minLength: 0)
                Button(claude.isReady ? "Check it" : (claude.needsNewExtension ? "Add it" : "Connect your Claude"), action: settings).buttonStyle(LineButton())
            }
        }
    }

    private var words: String {
        if claude.needsNewExtension { return "This \(Brand.name) came with a new add-on for Claude. Add it once more." }
        if !claude.isReady { return "Claude makes your cuts. It isn't connected yet." }
        return claude.problem == nil ? "Claude is set up, but you haven't checked it yet." : "Claude didn't answer when you checked it."
    }
}

/// Which Claude you use now, at the end of the notes.
struct YourClaude: View {
    let way: ClaudeLink.Way?
    let settings: () -> Void

    var body: some View {
        Block("Your Claude") {
            Button("Settings", action: settings).buttonStyle(.plain).foregroundStyle(Theme.soft).font(.system(size: 12))
        } content: {
            if let way { Text("\(way.name). \(way.about)").small() }
        }
    }
}

// MARK: - Waiting

/// What is happening with your question, and what you have to do. It stays in view whatever tool you use.
struct WaitingCard: View {
    let claude: ClaudeLink
    /// What Claude is doing for you, in words.
    let doing: String
    var isInSettings = false
    let stop: () -> Void

    var body: some View {
        if claude.way == .code || claude.turn?.isYours == false {
            working
        } else if claude.way == .app {
            inTheApp
        } else {
            byHand
        }
    }

    private var working: some View {
        Block("Claude is working") {
            if let turn = claude.turn { Text(turn.since, style: .timer).font(Theme.digits(15)).foregroundStyle(Theme.soft) }
        } content: {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(doing).words()
                Spacer(minLength: 0)
                stopButton
            }
            if claude.way == .app {
                Text(claude.isFirstTime
                    ? "Is it taking long? Claude may be asking there if it may hand in the answer. Choose Always allow."
                    : "Is it taking long? Claude may be asking you something there.").small()
            }
        }
    }

    @ViewBuilder
    private var inTheApp: some View {
        if claude.turn?.isOpened == true {
            Block("Your turn in Claude") {
                Text("Claude is open, with one line filled in. Press Return there, or the orange arrow. The answer comes in here by itself.").words()
                if claude.isFirstTime {
                    InClaude(line: claude.line)
                    Text("Does Claude ask if it may use \(Brand.name)? Choose Always allow.").small()
                } else {
                    Text("The caution above it is normal. Claude shows it every time that another app fills in a line. This one says: “\(claude.line)”").small()
                }
                Text("""
                    Can't find the line in Claude any more? Press Open Claude again, and a new chat opens with the same line. \
                    Does Claude say it can't find \(Brand.name)? Then do that too. \
                    Still nothing? Press Stop, then Add it again\(isInSettings ? "" : " in Settings").
                    """).small()
                HStack(spacing: 8) {
                    Button("Open Claude again") { claude.openClaude() }.buttonStyle(LineButton())
                    stopButton
                }
            }
        } else {
            Block("Before Claude opens") {
                Text("Claude opens with one line filled in, and a caution above it. You will see this:").words()
                InClaude(line: claude.line)
                Text("""
                    Claude shows that caution whenever another app fills in a line for you. It can't know who did it, so check the line yourself. \
                    Is it the one above? Then press Return there, or the orange arrow.
                    """).small()
                if let problem = claude.problem { ProblemNote(text: problem) }
                HStack(spacing: 8) {
                    Button("Open Claude") { claude.openClaude() }.buttonStyle(CommandButton())
                    stopButton
                }
            }
        }
    }

    private var byHand: some View {
        let isCopied = claude.turn?.isCopied == true
        return Block("Your turn in Claude") {
            GuideStep(1) { NextButton("Copy and open Claude", isNext: !isCopied) { claude.copyQuestion() } }
            GuideStep(2, "In the new chat, press Command and V, then Return.")
            if isCopied { Text("Claude can show a caution there, because \(Brand.name) filled in the first line. That is normal. It says: “\(claude.line)”").small() }
            GuideStep(3, "When Claude is done, copy its answer and come back.")
            GuideStep(4) { NextButton("Paste the answer", isNext: isCopied) { claude.pasteAnswer() } }
            if let problem = claude.problem { ProblemNote(text: problem) }
            stopButton
        }
    }

    private var stopButton: some View { Button("Stop", action: stop).buttonStyle(LineButton()) }
}

/// What you will see in Claude, drawn the way it looks there, so that nothing in it comes as a surprise.
struct InClaude: View {
    let line: String
    /// Word for word what the Claude app says, on 30 December 2026.
    static let caution = "Use caution before running this prompt. Malicious content could trick Claude into attempting harmful actions or sharing your data."

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color(red: 0.8, green: 0.2, blue: 0.23))
                Text(verbatim: Self.caution).words(Self.ink)
                Spacer(minLength: 0)
            }
            .paper()
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: line).words(Self.ink)
                HStack {
                    Image(systemName: "plus")
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Color(red: 0.79, green: 0.38, blue: 0.26), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .paper()
        }
        .font(.system(size: 12))
        .foregroundStyle(Self.ink)
        .padding(8)
        .background(Color(red: 0.9, green: 0.9, blue: 0.89), in: RoundedRectangle(cornerRadius: 10))
        .frame(maxWidth: 560)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A picture of Claude. At the top is a caution: \(Self.caution) Under it is the line: \(line) Next to that is an orange arrow.")
    }

    private static let ink = Color(red: 0.12, green: 0.12, blue: 0.12)
}

private extension View {
    /// The white boxes in Claude.
    func paper() -> some View { padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.white, in: RoundedRectangle(cornerRadius: 8)) }
}

extension View {
    /// Words that go on to the next line instead of being cut off.
    func words(_ colour: Color = Theme.white) -> some View { foregroundStyle(colour).fixedSize(horizontal: false, vertical: true) }
}
