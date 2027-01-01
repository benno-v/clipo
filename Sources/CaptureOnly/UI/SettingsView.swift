import AppKit
import SwiftUI

/// Settings: which Claude you use, whether it answers, connecting it from scratch, whether this Mac can hear what you say,
/// and who makes the app.
struct SettingsView<Rooms: View>: View {
    let claude: ClaudeLink
    /// Switches between the rooms.
    let rooms: Rooms
    /// Finds out whether this Mac can turn speech into text by itself, or what is in the way.
    let lookForHearing: @Sendable () async -> Transcriber.Readiness
    /// Takes back the question that is out: a check, or a cut that you asked for.
    let stop: () -> Void
    /// Goes to your projects, which is what comes next once your Claude answers.
    let goOn: () -> Void
    /// nil until it has looked.
    @State private var hearing: Transcriber.Readiness?
    /// macOS is asking you something about your voice.
    @State private var isAsking = false
    /// Only the packaged app has one.
    private let version = Bundle.main.bundleIdentifier == "com.benvermeulen.CaptureOnly" ? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String : nil

    init(claude: ClaudeLink, rooms: Rooms, lookForHearing: @escaping @Sendable () async -> Transcriber.Readiness, stop: @escaping () -> Void, goOn: @escaping () -> Void) {
        self.claude = claude
        self.rooms = rooms
        self.lookForHearing = lookForHearing
        self.stop = stop
        self.goOn = goOn
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                rooms
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Settings").font(.system(size: 30, weight: .semibold)).padding(.bottom, 26)
                    heading("Your connection to Claude")
                    card.frame(maxWidth: .infinity, alignment: .leading).background(Theme.deck)
                        .overlay { CornerMarks(length: 12).stroke(Theme.edge, lineWidth: 1.5) }
                    // Connecting comes first. After that your voice is what is left.
                    if claude.isReady {
                        voice
                        ways
                    } else {
                        ways
                        voice
                    }
                    heading("What Claude gets").padding(.top, 34)
                    whatClaudeGets
                    heading("About \(Brand.name)" + (version.map { " \($0)" } ?? "")).padding(.top, 34)
                    AboutTheApp()
                }
                .padding(.vertical, 38)
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity)
            }
        }
        .task {
            // Sees by itself that you added it in Claude, or that the Claude app is there now.
            while !Task.isCancelled {
                claude.look()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task {
            // Also sees that you switched something on, while you wait for it here.
            while !Task.isCancelled, hearing != .ready {
                if !isAsking { hearing = await lookForHearing() }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func heading(_ words: String) -> some View { Caps(words).accessibilityAddTraits(.isHeader).padding(.bottom, 10) }

    @ViewBuilder
    private var card: some View {
        if let turn = claude.turn {
            WaitingCard(claude: claude, doing: turn.isCheck ? "This is only a small question, so it doesn't take long." : "This one is for your video.", isInSettings: true, stop: stop)
        } else {
            VStack(alignment: .leading, spacing: 16) {
                if let way = claude.way, claude.isReady {
                    Connected(claude: claude, way: way, isVoiceNext: isVoiceNext, goOn: goOn)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(claude.needsNewExtension ? "Add \(Brand.name) to Claude once more" : "Connect your Claude, once").font(.system(size: 20, weight: .semibold))
                        Text(claude.needsNewExtension
                            ? "This version came with a new add-on, so that Claude can also write the texts that go with your videos. The two steps are right below."
                            : "Claude makes your cuts and writes your texts. \(Brand.name) has none of its own, so it works with the one you already use.").words(Theme.soft)
                    }
                }
                if let problem = claude.problem { ProblemNote(text: problem) }
            }
            .padding(18)
            .padding(.vertical, 3)
        }
    }

    @ViewBuilder
    private var ways: some View {
        heading(claude.isReady ? "Change it" : "Pick a way").padding(.top, 34)
        ClaudeWays(claude: claude).disabled(claude.turn != nil)
    }

    /// Directing starts with the words you said, so without this there is nothing to direct.
    @ViewBuilder
    private var voice: some View {
        heading("Your voice").padding(.top, 34)
        VStack(alignment: .leading, spacing: 9) {
            hearingLight
            Text("What you say is turned into text on this Mac. Your voice never leaves it.").words(Theme.soft)
            if case .notYet(let problem) = hearing {
                Text(problem.localizedDescription).words()
                HStack(spacing: 14) {
                    if problem == .notAsked {
                        NextButton("Check it now", isNext: !claude.needsYou, action: ask).disabled(isAsking)
                    } else {
                        if let place = problem.place { NextButton("Open System Settings", isNext: !claude.needsYou) { NSWorkspace.shared.open(place) } }
                        Text("This turns to Ready by itself.").small()
                    }
                }
                .padding(.top, 5)
            }
        }
        .lineSpacing(3)
    }

    @ViewBuilder
    private var hearingLight: some View {
        switch hearing {
        case .ready: StatusLight(name: "Ready", state: .ready)
        case .notYet(.notAsked) where !isAsking: StatusLight(name: "Not checked yet", state: .attention)
        case .notYet where !isAsking: StatusLight(name: "Not ready yet", state: .attention)
        default: Caps("Checking")
        }
    }

    private var isVoiceNext: Bool { if case .notYet = hearing { true } else { false } }

    private func ask() {
        isAsking = true
        Task {
            await Transcriber.ask()
            hearing = await lookForHearing()
            isAsking = false
        }
    }

    private var whatClaudeGets: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("""
                When you ask for a cut: the words you said, how long each line is, whether you clicked or moved the pointer during it, \
                the cut you have now, your notes and your taste. Of your own clips, it is what you wrote about them, how long they are and whether they have sound.
                """).words(Theme.soft)
            Text("""
                When you get a video ready to post: what you say and show in it, the texts you have now, your notes, your wishes for the texts, \
                and what you wrote about the way you write.
                """).words(Theme.soft)
            Text("The video, the sound, the pictures, your links and the names of your files stay on this Mac.").words(Theme.soft)
            Text("""
                It goes to the account that you are signed in to in Claude, and counts towards your plan there. \
                \(Brand.name) never sees your password or your other chats.
                """).words(Theme.soft)
        }
        .lineSpacing(3)
    }
}

/// Which Claude you use now, and whether it answers.
private struct Connected: View {
    let claude: ClaudeLink
    let way: ClaudeLink.Way
    /// This Mac can't turn your voice into text yet, so that comes next.
    let isVoiceNext: Bool
    let goOn: () -> Void

    var body: some View {
        StatusLight(name: claude.problem != nil ? "No answer" : (claude.needsYou ? "Not checked yet" : "Connected"), state: claude.needsYou ? .attention : .ready)
        VStack(alignment: .leading, spacing: 7) {
            Text(way.name).font(.system(size: 20, weight: .semibold))
            Text(way.about).words(Theme.soft)
        }
        if let greeting = claude.greeting, !greeting.isEmpty {
            Text(verbatim: "“\(greeting)”").font(.system(size: 15)).lineSpacing(3).words(Theme.ice).textSelection(.enabled)
            if isVoiceNext {
                Text("One thing is left: your voice, right below.").words()
            } else {
                HStack(spacing: 14) {
                    Button("Go to your projects", action: goOn).buttonStyle(CommandButton())
                    Text("That was all. Now record something, or press Direct next to a recording you have.").small()
                }
            }
        }
        HStack(spacing: 14) {
            NextButton(claude.lastAnswer == nil && claude.problem == nil ? "Check it now" : "Check it again", isNext: claude.needsYou) { Task { await claude.check() } }
            if let last = claude.lastAnswer {
                Text("Claude last answered on \(last.formatted(date: .long, time: .shortened)).").small()
            } else {
                Text("It sends Claude one small question, the way a cut goes. Nothing of yours is in it.").small()
            }
        }
    }
}

/// The ways to reach your Claude, the easiest one first, and starting from scratch.
private struct ClaudeWays: View {
    let claude: ClaudeLink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            row("The Claude app", aboutTheApp, .app) {
                if claude.hasExtension, claude.way == .app {
                    Button("Add it again") { claude.addExtension() }.buttonStyle(LineButton())
                } else if claude.hasExtension {
                    NextButton("Use the Claude app", isNext: !claude.isReady) { claude.pick(.app) }
                } else if !claude.hasClaudeApp {
                    NextButton("Get the Claude app", isNext: !claude.isReady) { claude.getClaudeApp() }
                } else if !isAdding {
                    NextButton("Add \(Brand.name) to Claude", isNext: !claude.isReady) { claude.addExtension() }
                }
            }
            if isAdding { AddToClaude(claude: claude).padding(.horizontal, 12).padding(.bottom, 20) }
            Hairline()
            row("Copy and paste", "Nothing to install. It works with Claude in your browser too.", .paste) {
                if claude.way != .paste { Button("Use copy and paste") { claude.pick(.paste) }.buttonStyle(LineButton()) }
            }
            Hairline()
            if claude.hasCode {
                row("Claude Code", "It is set up on this Mac, with Terminal.", .code) {
                    if claude.way != .code { Button("Use Claude Code") { claude.pick(.code) }.buttonStyle(LineButton()) }
                }
                Hairline()
            }
            if claude.isReady {
                row("Start from scratch", "\(Brand.name) forgets which Claude you use, and you connect it the way someone new does. Your projects, recordings and cuts stay.") {
                    Button("Start from scratch") { claude.startOver() }.buttonStyle(LineButton())
                }
                Hairline()
            }
        }
    }

    /// You pressed the button to add it, and still have to press Install in Claude.
    private var isAdding: Bool { claude.way == .app && claude.hasClaudeApp && !claude.hasExtension }

    private var aboutTheApp: String {
        if isAdding { return claude.needsNewExtension ? "Your Claude still has the add-on of an earlier \(Brand.name)." : "Two steps, and you only do this once." }
        if claude.hasExtension, claude.way == .app { return "Does Claude say it can't find \(Brand.name)? Then add it again." }
        if claude.hasExtension { return "You press Return in Claude, and the next cut comes in here by itself." }
        if claude.hasClaudeApp { return "The easiest way. It puts a small add-on in your Claude app, so that Claude and \(Brand.name) can talk." }
        return "The easiest way. Get the app, sign in to it, then come back here."
    }

    private func row(_ name: String, _ about: String, _ way: ClaudeLink.Way? = nil, @ViewBuilder _ action: () -> some View) -> some View {
        SettingsRow(name: name, about: about) {
            if let way, claude.way == way, claude.isReady { StatusLight(name: "In use", state: claude.needsYou ? .attention : .ready) }
            action()
        }
    }
}

/// One line in Settings: what it is, a few words about it, and what you can press.
private struct SettingsRow<End: View>: View {
    let name: String
    let about: String
    @ViewBuilder let end: End

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.system(size: 14, weight: .medium))
                Text(about).small()
            }
            Spacer(minLength: 0)
            end
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
    }
}

/// Who makes the app, and how you can follow along or help. It asks for nothing, and the app works the same without it.
private struct AboutTheApp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("I built \(Brand.name) fully with AI, and I find it very useful. It is free, and you don't have to subscribe to use it.")
                .lineSpacing(3).words(Theme.soft)
            Text("Benjamin Vermeulen, The Vermeulen Group").small().padding(.top, 7).padding(.bottom, 16)
            Hairline()
            SettingsRow(name: "Do you like it?", about: "Follow or subscribe to support my work.") {
                HStack(spacing: 8) {
                    link("YouTube", Links.youTube)
                    link("X", Links.x)
                    link("Substack", Links.substack)
                }
            }
            Hairline()
            SettingsRow(name: "Can you make it better?", about: "Everybody is welcome to help on GitHub, also when you're not a developer.") {
                link("GitHub", Links.gitHub)
            }
            Hairline()
        }
    }

    private func link(_ name: String, _ place: URL) -> some View {
        Button(name) { NSWorkspace.shared.open(place) }.buttonStyle(LineButton()).help(place.absoluteString)
    }
}

/// What you do in the Claude app after you pressed the button here.
private struct AddToClaude: View {
    let claude: ClaudeLink
    /// The first time, you come here with a button that opens Claude. With a new add-on you still have to press one.
    @State private var isOpen = false

    var body: some View {
        let isNew = claude.needsNewExtension
        VStack(alignment: .leading, spacing: 11) {
            GuideStep(1, isNew
                ? "Press Open it in Claude. Claude shows the new add-on, and you press Install there, or Update if it says that. If it asks if you are sure, press it again."
                : "Claude opens and shows \(Brand.name)'s add-on. Press Install there. It asks if you are sure, so press Install again.")
            GuideStep(2, "Come back here and press Done.")
            HStack(spacing: 8) {
                if isNew, !isOpen {
                    Button("Open it in Claude") {
                        claude.addExtension()
                        isOpen = true
                    }
                    .buttonStyle(CommandButton())
                } else {
                    Button("Done") { claude.finishAdding() }.buttonStyle(CommandButton())
                    Button("Open it again") { claude.addExtension() }.buttonStyle(LineButton())
                }
            }
            .padding(.vertical, 2)
            Text("""
                Claude calls an add-on an extension. It warns you that one can reach everything on this Mac, and says that about every \
                extension that you add from a file. This one only uses one small folder of its own, in Movies.
                """).small()
            Text("""
                Does Claude say that it has \(Brand.name) already? \(isNew
                    ? "Then take the old one out first: in Claude, open Settings, then Desktop app, and press Manage next to Extensions."
                    : "Then press Done.") \
                Nothing happens there? Quit Claude, then press Open it again. \
                If your work has switched off extensions, use copy and paste.
                """).small()
        }
    }
}
