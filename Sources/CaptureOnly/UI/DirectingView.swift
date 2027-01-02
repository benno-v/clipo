import AppKit
import SwiftUI

/// What the panel on the right of the Directing room shows.
enum DirectingTool: String, CaseIterable {
    case notes = "Notes"
    case moment = "Moment"
    case pictures = "Pictures"
    case style = "Style"
}

/// The Directing room: watch the cut, say what you think, and Claude makes the next one. Its last step is everything that
/// you need to post the video.
struct DirectingView<Rooms: View>: View {
    let model: DirectingModel
    let projects: ProjectsModel
    /// Switches between the rooms.
    let rooms: Rooms
    let tool: DirectingTool
    let page: PostPage

    var body: some View {
        Group {
            switch model.stage {
            case .ready:
                if model.posting.isOpen { PostDesk(model: model, rooms: rooms, page: page) } else { DirectingDesk(model: model, rooms: rooms, tool: tool) }
            case .library: page { RecordingLibrary(model: model) }
            case .reading(let done): page {
                if model.isNew {
                    WhatToMake(model: model, done: done)
                } else if MicrophonePermission.comesFirst {
                    Text("macOS asks first if \(Brand.name) may use the microphone. Press Allow.").foregroundStyle(Theme.soft)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            case .failed(let why, let problem): page { NotYet(model: model, why: why, problem: problem) }
            }
        }
        .onAppear { if model.stage == .library { model.refresh() } }
        // You may have just come back from Claude.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.stage == .library || !model.claudeReady { model.refresh() }
        }
        .onDisappear { model.pause() }
    }

    /// A screen without the tools, under the switch between the rooms.
    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                rooms
                ProjectMenu(model: projects, hasEarlier: true, height: 28).frame(width: 260)
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            Hairline()
            if let problem = projects.problem { ProblemNote(text: problem) { projects.dismissProblem() }.padding(18) }
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Why this recording can't be directed yet, and what you do about it.
private struct NotYet: View {
    let model: DirectingModel
    let why: String
    let problem: Transcriber.Problem?
    /// You went to System Settings, so trying it again comes next.
    @State private var hasBeenThere = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Caps(problem == .notAsked ? "One question first" : "Can't be directed yet", Theme.amber)
            Text(why).font(.system(size: 17)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                if problem == .notAsked {
                    Button("Go on") { Task { await Transcriber.ask(); model.tryAgain() } }.buttonStyle(CommandButton())
                } else {
                    if let place = problem?.place {
                        NextButton("Open System Settings", isNext: !hasBeenThere) { hasBeenThere = NSWorkspace.shared.open(place) }
                    }
                    NextButton("Try again", isNext: problem?.place == nil || hasBeenThere) { model.tryAgain() }
                }
                Button("All recordings") { model.close() }.buttonStyle(LineButton())
            }
            if problem?.place != nil { Text("After that, come back here and press Try again. Your recording is safe.").small() }
        }
        .padding(34)
        .frame(width: 560, alignment: .leading)
        .background(Theme.deck)
        .overlay { CornerMarks(length: 14).stroke(Theme.edge, lineWidth: 1.5) }
    }
}

// MARK: - Choosing a recording

private struct RecordingLibrary: View {
    let model: DirectingModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("What are we directing?").font(.system(size: 30, weight: .semibold))
                Text("Pick a recording. You watch, you say what you think, and Claude does the editing.")
                    .foregroundStyle(Theme.soft).padding(.top, 8).padding(.bottom, 26)
                if !model.claudeReady {
                    ConnectFirst(claude: model.claude, connect: model.goToSettings).frame(maxWidth: .infinity, alignment: .leading).padding(22).background(Theme.deck)
                        .overlay { CornerMarks(length: 12).stroke(Theme.edge, lineWidth: 1.5) }
                        .padding(.bottom, 28)
                }
                Hairline()
                if model.recordings.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Caps(model.project == nil ? "No project yet" : "No recordings in this project yet")
                        Text(model.project == nil ? "Make a project first, under Projects."
                            : "Switch to Record, turn on your camera and microphone, and talk through something you know.").foregroundStyle(Theme.soft)
                    }
                    .padding(.vertical, 26)
                }
                ForEach(model.recordings) { item in
                    RecordingRow(item: item) { model.open(item) }
                    Hairline()
                }
            }
            .padding(.vertical, 38)
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
    }
}

/// One recording, with a picture from it so you can tell which one it is.
private struct RecordingRow: View {
    let item: DirectableRecording
    let open: () -> Void
    @State private var look = RecordingLook()
    @State private var isUnderPointer = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 18) {
                RecordingPicture(look: look)
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.date.formatted(date: .complete, time: .shortened)).font(.system(size: 15, weight: .medium))
                    Text(item.about).small()
                }
                Spacer()
                if item.hasCuts { StatusLight(name: "In progress", state: .ready) }
                if let length = look.length { Text(clock(length)).font(Theme.digits(20)).foregroundStyle(Theme.soft) }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.dim)
            }
            .padding(.vertical, 13)
            .padding(.horizontal, 12)
            .background(isUnderPointer && item.voice != nil ? Theme.white.opacity(0.05) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.voice == nil)
        .opacity(item.voice == nil ? 0.5 : 1)
        .onHover { isUnderPointer = $0 }
        .task(id: item.id) { look = await RecordingLook.load(item) }
    }
}

// MARK: - The first time

/// You say what to make while the app is still writing down your words.
private struct WhatToMake: View {
    let model: DirectingModel
    let done: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What are we making?").font(.system(size: 30, weight: .semibold))
            Text("You can make more videos from the same recording later.").foregroundStyle(Theme.soft).padding(.top, 8)
            HStack(spacing: 18) {
                choice(.wide, "A full-size video", "For YouTube, 16:9. You can cut shorts from it afterwards.")
                choice(.tall, "A short", "Upright, 9:16. Thirty to sixty seconds works best.")
            }
            .padding(.top, 28)
            VStack(alignment: .leading, spacing: 10) {
                LineProgress(done: done)
                HStack {
                    Text(model.wanted == nil || done < 1 ? "Writing down what you said. This happens on your Mac, and the sound isn't sent anywhere.\(Transcriber.pace)" : "Ready").small()
                    Spacer()
                    Text("\(Int(done * 100))%").font(Theme.digits(15)).foregroundStyle(Theme.soft)
                }
            }
            .padding(.top, 34)
            Button("Cancel") { model.close() }.buttonStyle(LineButton()).padding(.top, 22)
        }
        .frame(width: 660)
    }

    private func choice(_ format: VideoFormat, _ name: String, _ about: String) -> some View {
        FormatCard(format: format, name: name, about: about, isOn: model.wanted == format) { model.choose(format) }
            .disabled(model.wanted != nil)
            .opacity(model.wanted == nil || model.wanted == format ? 1 : 0.35)
    }
}

private struct FormatCard: View {
    let format: VideoFormat
    let name: String
    let about: String
    let isOn: Bool
    let choose: () -> Void
    @State private var isUnderPointer = false

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 18) {
                FormatSign(format: format, height: format == .wide ? 62 : 78, line: 1.5).foregroundStyle(isOn ? Theme.ice : Theme.white)
                    .frame(height: 78, alignment: .bottomLeading)
                VStack(alignment: .leading, spacing: 5) {
                    Text(name).font(.system(size: 17, weight: .semibold))
                    Text(about).small().multilineTextAlignment(.leading)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 210, alignment: .topLeading)
            .background(isUnderPointer || isOn ? Theme.raised : Theme.deck)
            .overlay { CornerMarks(length: 14).stroke(isOn || isUnderPointer ? Theme.ice : Theme.edge, lineWidth: 1.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isUnderPointer = $0 }
    }
}

/// An outline in the shape of the video.
struct FormatSign: View {
    let format: VideoFormat
    var height: CGFloat = 11
    var line: CGFloat = 1.3

    var body: some View {
        RoundedRectangle(cornerRadius: max(1.5, height / 14)).strokeBorder(lineWidth: line)
            .frame(width: height * format.size.width / format.size.height, height: height)
            .accessibilityHidden(true)
    }
}
