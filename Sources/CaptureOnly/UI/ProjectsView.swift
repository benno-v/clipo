import AppKit
import SwiftUI

/// The Projects room: every project, what is in it and how much room it takes, and the folder that
/// all of them are in.
struct ProjectsView<Rooms: View>: View {
    let model: ProjectsModel
    let claude: ClaudeLink
    /// Switches between the rooms.
    let rooms: Rooms
    /// Goes to the Record room, for this project.
    let record: (Project) -> Void
    /// Opens a recording in the Directing room.
    let direct: (DirectableRecording, Project) -> Void
    let settings: () -> Void
    @State private var naming: Naming?
    @State private var throwing: Throwing?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                rooms
                if model.shown != nil {
                    Button { model.show(nil) } label: { Label("All projects", systemImage: "chevron.left") }.buttonStyle(LineButton())
                }
                Spacer()
                if let busy = model.busy {
                    ProgressView().controlSize(.small)
                    Text(busy).foregroundStyle(Theme.soft).lineLimit(1)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 46)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ProjectNotes(model: model, pick: pickFolder)
                    if let contents = model.shown.flatMap({ model.contents(of: $0) }) {
                        ProjectPage(model: model, contents: contents, record: { record(contents.project) }, direct: { direct($0, contents.project) },
                                    naming: $naming, throwing: $throwing)
                            .id(contents.id)
                    } else if model.isReady, model.missing == nil {
                        ProjectList(model: model, claude: claude, pick: pickFolder, settings: settings, naming: $naming, throwing: $throwing)
                    }
                }
                .padding(.vertical, 36)
                .frame(maxWidth: 940, alignment: .leading)
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $naming) { ask in
            switch ask {
            case .new: NameSheet(title: "A new project", button: "Make the project") { name in model.show(model.make(name)) }
            case .other(let project): NameSheet(title: "Another name for this project", button: "Rename", name: project.name) { model.rename(project, to: $0) }
            case .taking(let recording, let old):
                NameSheet(title: "A new project for this recording", button: "Make it and move the recording") { name in
                    guard let new = model.make(name) else { return }
                    model.show(new)
                    model.move(recording, from: old, to: new)
                }
            }
        }
        .sheet(item: Binding(get: { model.plan }, set: { _ in model.forgetPlan() })) { PlanSheet(model: model, plan: $0) }
        .alert(throwing?.title ?? "", isPresented: Binding(get: { throwing != nil }, set: { if !$0 { throwing = nil } }), presenting: throwing) { item in
            Button("Move to the Bin", role: .destructive, action: item.run)
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.text) }
    }

    /// macOS only lets the app into another folder when you pick it in this window.
    private func pickFolder() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
        panel.directoryURL = model.folder.deletingLastPathComponent()
        panel.prompt = "Work from here"
        panel.message = "Choose the folder that your projects go in. It may have other things in it too: the app leaves those alone."
        if panel.runModal() == .OK, let folder = panel.url { model.pick(folder) }
    }
}

// MARK: - Asking

/// A name that is being asked for.
private enum Naming: Identifiable {
    case new
    case other(Project)
    /// A new project, for a recording from another one.
    case taking(DirectableRecording, Project)

    var id: String {
        switch self {
        case .new: "new"
        case .other(let project): project.id
        case .taking(let recording, _): recording.screen.path
        }
    }
}

/// Something that goes to the Bin once you say yes.
private struct Throwing {
    var title: String
    var text: String
    var run: () -> Void
}

/// Asks what a project is called. The app makes the folders by itself.
struct NameSheet: View {
    private let title: String
    private let button: String
    private let done: (String) -> Void
    private let isNew: Bool
    @State private var name: String
    @State private var isDone = false
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    init(title: String, button: String, name: String = "", done: @escaping (String) -> Void) {
        self.title = title
        self.button = button
        self.done = done
        isNew = name.isEmpty
        _name = State(initialValue: name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 20, weight: .semibold))
            TextField("What is it about?", text: $name)
                .textFieldStyle(.plain).font(.system(size: 15))
                .focused($isTyping)
                .padding(.horizontal, 12).frame(height: 38)
                .field(isActive: isTyping)
                .onSubmit(save)
            if isNew { Text("It gets a folder with everything in its place: your recordings, the finished videos, and what you need to post them.").small() }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(LineButton()).keyboardShortcut(.cancelAction)
                Button(button, action: save).buttonStyle(CommandButton()).keyboardShortcut(.defaultAction).disabled(Project.clean(name).isEmpty)
            }
            .padding(.top, 6)
        }
        .padding(26)
        .frame(width: 470)
        .sheetLook()
        .onAppear { isTyping = true }
    }

    private func save() {
        guard !isDone, !Project.clean(name).isEmpty else { return }
        isDone = true
        dismiss()
        done(name)
    }
}

/// What to know and to choose before the app works from another folder.
struct PlanSheet: View {
    let model: ProjectsModel
    let plan: ProjectsModel.Plan

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Work from “\(plan.folder.lastPathComponent)”?").font(.system(size: 20, weight: .semibold))
            Text(model.place(of: plan.folder)).small()
            ForEach(plan.advice, id: \.self) { ProblemNote(text: $0) }
            if plan.projects > 0 {
                Text("You have \(count(plan.projects, "project", "projects")) in “\(model.folder.lastPathComponent)”, \(plan.bytes.asSize) together. On another drive that takes a while, and the old ones go to the Bin.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                if plan.projects > 0 {
                    Button("Take my projects along") { model.carryOut(moving: true) }.keyboardShortcut(.defaultAction)
                    Button("Leave them where they are") { model.carryOut(moving: false) }
                } else {
                    Button("Work from here") { model.carryOut(moving: false) }.keyboardShortcut(.defaultAction)
                }
                Button("Cancel") { model.forgetPlan() }.keyboardShortcut(.cancelAction)
            }
            .buttonStyle(LineButton(isWide: true))
            .padding(.top, 6)
        }
        .padding(26)
        .frame(width: 470)
        .sheetLook()
    }
}

private extension View {
    /// A window over the window looks like the rest of the app.
    func sheetLook() -> some View { background(Theme.deck).font(.system(size: 13)).foregroundStyle(Theme.white).preferredColorScheme(.dark).tint(Theme.ice) }
}

// MARK: - What needs you

private struct ProjectNotes: View {
    let model: ProjectsModel
    let pick: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let missing = model.missing {
                VStack(alignment: .leading, spacing: 16) {
                    Caps("Your folder isn't there", Theme.amber)
                    Text(missing).font(.system(size: 17)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("Try again") { Task { await model.refresh() } }.buttonStyle(CommandButton())
                        Button("Choose a folder", action: pick).buttonStyle(LineButton())
                        Button("Use the one in Movies") { model.useMovies() }.buttonStyle(LineButton())
                    }
                }
                .padding(30)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.deck)
                .overlay { CornerMarks(length: 14).stroke(Theme.edge, lineWidth: 1.5) }
            }
            if let problem = model.problem { ProblemNote(text: problem) { model.dismissProblem() } }
            if let project = model.rescued {
                ProblemNote(text: "The last recording in “\(project)” was cut off, probably because the app, your Mac or its drive stopped. All but the last ten seconds or so is saved. Only the pointer is missing.") {
                    model.dismissRescued()
                }
            }
        }
        .padding(.bottom, model.missing == nil && model.problem == nil && model.rescued == nil ? 0 : 26)
    }
}

// MARK: - All projects

private struct ProjectList: View {
    let model: ProjectsModel
    let claude: ClaudeLink
    let pick: () -> Void
    let settings: () -> Void
    @Binding var naming: Naming?
    @Binding var throwing: Throwing?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(model.all.isEmpty ? "Start with a project" : "Your projects").font(.system(size: 30, weight: .semibold))
            Spacer()
            Button("New project") { naming = .new }.buttonStyle(CommandButton()).keyboardShortcut("n").disabled(model.busy != nil || model.inUse != nil)
        }
        VStack(spacing: 9) {
            FolderLine(model: model, pick: pick)
            ClaudeLine(claude: claude, settings: settings)
        }
        .padding(.top, 10).padding(.bottom, 24)
        if model.all.isEmpty { firstSteps.padding(.bottom, 30) } else {
            if model.all.count > 1 {
                Choices("Order", ProjectsModel.Order.allCases.map { ($0, $0.rawValue) }, now: model.order) { model.order = $0 }
                    .frame(width: 250).padding(.bottom, 12)
            }
            Hairline()
            ForEach(model.sorted) { item in row(item) }
        }
        if let earlier = model.earlier {
            Caps("From before there were projects").padding(.top, 34).padding(.bottom, 10)
            Hairline()
            row(earlier)
        }
    }

    private func row(_ contents: ProjectContents) -> some View {
        VStack(spacing: 0) {
            ProjectRow(contents: contents, isCurrent: contents.project == model.current) { model.show(contents.project) } menu: {
                ProjectActions(model: model, contents: contents, naming: $naming, throwing: $throwing)
            }
            Hairline()
        }
    }

    private var firstSteps: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("A project is one folder with everything for a video, or for a few that belong together.").fixedSize(horizontal: false, vertical: true)
            GuideStep(1, "Give it a name. The app makes the folders in it: Recordings, Full size, Shorts, Ready to post, Clips and Music.")
            GuideStep(2, "Record into it. Every recording gets its own folder, so nothing gets mixed up.")
            GuideStep(3, "Direct your videos. The finished ones land in Full size and Shorts by themselves.")
            GuideStep(4, "Get a video ready to post. Its thumbnails and texts land in Ready to post, one folder for each video.")
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.deck)
        .overlay { CornerMarks(length: 12).stroke(Theme.edge, lineWidth: 1.5) }
    }
}

/// Where your projects are, how much there is, and how much room is left.
private struct FolderLine: View {
    let model: ProjectsModel
    let pick: () -> Void

    var body: some View {
        let isLittle = (model.room ?? .max) < Drive.little
        HStack(spacing: 10) {
            Image(systemName: "folder").foregroundStyle(Theme.soft)
            Text(model.place(of: model.folder)).lineLimit(1).truncationMode(.middle)
            if let room = model.room {
                Text("\(model.all.isEmpty ? "" : model.bytes.asSize + " used, ")\(room.asSize) free").foregroundStyle(isLittle ? Theme.amber : Theme.soft).lineLimit(1)
                    .help(isLittle ? "An hour of recording takes up to 20 GB" : "")
            }
            Spacer(minLength: 0)
            Menu("Folder") {
                Button("Show in Finder") { show(model.folder) }.disabled(model.all.isEmpty)
                Divider()
                Button("Choose another folder…", action: pick)
                Button("Use the one in Movies") { model.useMovies() }.disabled(model.isStandard)
            }
            .menuStyle(.button).buttonStyle(LineButton()).menuIndicator(.hidden).fixedSize()
            .disabled(model.busy != nil || model.inUse != nil)
        }
    }
}

private struct ProjectRow<Actions: View>: View {
    let contents: ProjectContents
    let isCurrent: Bool
    let open: () -> Void
    @ViewBuilder let menu: Actions
    @State private var look = RecordingLook()
    @State private var isUnderPointer = false

    var body: some View {
        HStack(spacing: 14) {
            Button(action: open) {
                HStack(spacing: 18) {
                    RecordingPicture(look: look)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(contents.project.name).font(.system(size: 16, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(about(contents)).small()
                        Text("Changed \(contents.changed.formatted(.relative(presentation: .named)))").font(.system(size: 12)).foregroundStyle(Theme.dim)
                    }
                    Spacer(minLength: 0)
                    if isCurrent { StatusLight(name: "Last used", state: .ready) }
                    Text(contents.bytes.asSize).font(Theme.digits(17)).foregroundStyle(Theme.soft)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            DotsMenu("What to do with \(contents.project.name)") { menu }
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 12)
        .background(isUnderPointer ? Theme.white.opacity(0.05) : .clear)
        .onHover { isUnderPointer = $0 }
        .contextMenu { menu }
        .task(id: contents.recordings.first?.id) {
            if let newest = contents.recordings.first { look = await RecordingLook.load(newest.recording) }
        }
    }
}

/// What you can do with a project as a whole.
private struct ProjectActions: View {
    let model: ProjectsModel
    let contents: ProjectContents
    @Binding var naming: Naming?
    @Binding var throwing: Throwing?

    var body: some View {
        let project = contents.project, isLocked = model.isLocked(project)
        Button("Show in Finder") { show(project.folder) }
        if !project.isEarlier {
            Button("Rename…") { naming = .other(project) }.disabled(isLocked)
            Divider()
            Button("Keep only the finished videos…") {
                throwing = Throwing(title: "Keep only the finished videos of “\(project.name)”?",
                                    text: "The folder Recordings goes to the Bin, with \(count(contents.recordings.count, "recording", "recordings")), all your cuts and anything else in it. That frees \(contents.recordings.reduce(0) { $0 + $1.bytes }.asSize) once you empty the Bin. You can't make new cuts after that. The finished videos stay, and so do the folders under Ready to post, your clips and your music.") {
                    model.discardRecordings(in: project)
                }
            }
            .disabled(isLocked || contents.recordings.isEmpty || contents.finished.isEmpty)
            Button("Move to the Bin…", role: .destructive) {
                throwing = Throwing(title: "Move “\(project.name)” to the Bin?",
                                    text: "Everything in its folder goes, also what you put there yourself: \(about(contents)). It is \(contents.bytes.asSize), and that room is only free once you empty the Bin. Until then you can put it back in Finder.") {
                    model.discard(project)
                }
            }
            .disabled(isLocked)
        }
    }
}

// MARK: - One project

private struct ProjectPage: View {
    let model: ProjectsModel
    let contents: ProjectContents
    let record: () -> Void
    let direct: (DirectableRecording) -> Void
    @Binding var naming: Naming?
    @Binding var throwing: Throwing?

    private var project: Project { contents.project }
    private var isLocked: Bool { model.isLocked(project) }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(project.name).font(.system(size: 30, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Text("\(about(contents)). \(contents.bytes.asSize)").foregroundStyle(Theme.soft)
            }
            Spacer(minLength: 20)
            if !project.isEarlier {
                Button(action: record) { Label("Record", systemImage: "circle.fill") }.buttonStyle(CommandButton(fill: Theme.redFill, ink: .white)).disabled(model.busy != nil)
            }
            DotsMenu("What to do with this project", height: 32) { ProjectActions(model: model, contents: contents, naming: $naming, throwing: $throwing) }
        }
        .padding(.bottom, project.isEarlier ? 14 : 30)
        if project.isEarlier {
            Text("These were made before there were projects. They still work from here. To put one in a project, press the dots next to it.")
                .foregroundStyle(Theme.soft).padding(.bottom, 30)
        }
        group("Recordings", isEmpty: contents.recordings.isEmpty, "Nothing recorded yet. Press Record, and talk through something you know.") {
            ForEach(contents.recordings) { item in RecordingItem(item: item, isLocked: model.busy != nil, direct: { direct(item.recording) }) { recordingActions(item) } }
        }
        group("Full size", isEmpty: contents.finished(.wide).isEmpty, "Your finished 16:9 videos land here.") { videos(.wide) }
        group("Shorts", isEmpty: contents.finished(.tall).isEmpty, "Your finished shorts land here.") { videos(.tall) }
        group("Ready to post", isEmpty: contents.packages.isEmpty, "The thumbnails and texts for your videos land here, one folder for each.") {
            ForEach(contents.packages) { item in PackageItem(item: item) { packageActions(item) } }
        }
        if !contents.own.isEmpty {
            group("Clips and music", isEmpty: false, "") {
                ForEach(contents.own) { item in OwnItem(item: item) { ownActions(item) } }
            }
        }
    }

    private func group(_ name: String, isEmpty: Bool, _ words: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Caps(name).accessibilityAddTraits(.isHeader).padding(.bottom, 10)
            Hairline()
            if isEmpty {
                Text(words).foregroundStyle(Theme.dim).padding(.vertical, 15).padding(.horizontal, 12)
                Hairline()
            } else {
                rows()
            }
        }
        .padding(.bottom, 30)
    }

    private func videos(_ format: VideoFormat) -> some View {
        ForEach(contents.finished(format)) { item in VideoItem(item: item) { videoActions(item) } }
    }

    @ViewBuilder
    private func recordingActions(_ item: ProjectContents.Recording) -> some View {
        Button("Show in Finder") { show(item.recording.screen) }
        Menu("Move to another project") {
            ForEach(model.all.filter { $0.project != project }) { other in
                Button(other.project.name) { model.move(item.recording, from: project, to: other.project) }.disabled(model.isLocked(other.project))
            }
            Divider()
            Button("New project…") { naming = .taking(item.recording, project) }
        }
        .disabled(isLocked || model.inUse != nil)
        Divider()
        Button("Move to the Bin…", role: .destructive) {
            throwing = Throwing(title: "Move this recording to the Bin?",
                                text: "It is from \(day(item.recording.date)), and it is \(item.bytes.asSize). That room is only free once you empty the Bin. All your cuts go along, and so does \(project.hasOwnFolder(item.recording) ? "anything else in its folder" : "any other file with its name"). Finished videos stay.") {
                model.discard(item.recording, in: project)
            }
        }
        .disabled(isLocked)
    }

    @ViewBuilder
    private func videoActions(_ item: ProjectContents.Finished) -> some View {
        Button("Show in Finder") { show(item.file) }
        Divider()
        Button("Move to the Bin…", role: .destructive) {
            throwing = Throwing(title: "Move “\(item.name)” to the Bin?", text: "It is \(item.bytes.asSize). As long as you keep the recording, you can make it again from the same cut.") {
                model.discard(item, in: project)
            }
        }
        .disabled(isLocked)
    }

    @ViewBuilder
    private func packageActions(_ item: ProjectContents.Package) -> some View {
        Button("Show in Finder") { show(item.folder) }
        Divider()
        Button("Move to the Bin…", role: .destructive) {
            throwing = Throwing(title: "Move “\(item.name)” to the Bin?",
                                text: "Everything in this folder goes, also what you changed or put there yourself. The finished video stays, and so do the texts in the app, so you can make the folder again.") {
                model.discard(item, in: project)
            }
        }
        .disabled(isLocked)
    }

    @ViewBuilder
    private func ownActions(_ item: ProjectContents.Own) -> some View {
        Button("Show in Finder") { show(item.file) }
        Divider()
        Button("Move to the Bin…", role: .destructive) {
            throwing = Throwing(title: "Move “\(item.name)” to the Bin?", text: "This is the app's copy, \(item.bytes.asSize). Your original stays where it is. Cuts that use it go on without it.") {
                model.discard(item, in: project)
            }
        }
        .disabled(isLocked)
    }
}

/// One line on the page of a project. The dots and a right click open the same menu.
private struct ItemRow<Picture: View, Extra: View, Actions: View>: View {
    let name: String
    let about: String
    @ViewBuilder let picture: Picture
    @ViewBuilder let extra: Extra
    @ViewBuilder let menu: Actions

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                picture
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    Text(about).small()
                }
                Spacer(minLength: 0)
                extra
                DotsMenu("What to do with \(name)") { menu }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .contextMenu { menu }
            Hairline()
        }
    }
}

private struct RecordingItem<Actions: View>: View {
    let item: ProjectContents.Recording
    let isLocked: Bool
    let direct: () -> Void
    @ViewBuilder let menu: Actions
    @State private var look = RecordingLook()

    var body: some View {
        ItemRow(name: day(item.recording.date), about: "\(item.recording.about). \(item.bytes.asSize)") { RecordingPicture(look: look, width: 107) } extra: {
            if item.recording.hasCuts { StatusLight(name: "In progress", state: .ready) }
            Length(seconds: look.length)
            Button("Direct", action: direct).buttonStyle(LineButton()).disabled(isLocked || item.recording.voice == nil)
        } menu: { menu }
        .task(id: item.id) { look = await RecordingLook.load(item.recording) }
    }
}

private struct VideoItem<Actions: View>: View {
    let item: ProjectContents.Finished
    @ViewBuilder let menu: Actions
    @State private var look = RecordingLook()

    var body: some View {
        ItemRow(name: item.name, about: "\(day(item.date)). \(item.bytes.asSize)") { VideoPicture(look: look, format: item.format) } extra: {
            Length(seconds: look.length)
            Button { NSWorkspace.shared.open(item.file) } label: { Text("Play").frame(minWidth: 36) }.buttonStyle(LineButton()).help("Opens it in your video player")
        } menu: { menu }
        .task(id: item.id) { look = await RecordingLook.load(video: item.file) }
    }
}

/// The folder for one video, with its thumbnail.
private struct PackageItem<Actions: View>: View {
    let item: ProjectContents.Package
    @ViewBuilder let menu: Actions
    @State private var picture: CGImage?

    var body: some View {
        ItemRow(name: item.name, about: "\(day(item.date)). \(item.bytes.asSize)") {
            Group {
                if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFit() } else { Image(systemName: "folder").foregroundStyle(Theme.soft) }
            }
            .frame(width: 107, height: 60)
            .background(Theme.deck, in: RoundedRectangle(cornerRadius: 3))
        } extra: {
            Button { NSWorkspace.shared.open(item.folder) } label: { Text("Open").frame(minWidth: 36) }.buttonStyle(LineButton()).help("Opens the folder in Finder")
        } menu: { menu }
        // The app draws it again when you change something about it.
        .task(id: item) {
            guard let file = item.picture else { return picture = nil }
            picture = await Task.detached { Thumbnail.small(file, longest: 240) }.value
        }
    }
}

private struct OwnItem<Actions: View>: View {
    let item: ProjectContents.Own
    @ViewBuilder let menu: Actions

    var body: some View {
        ItemRow(name: item.name, about: "\(item.kind == .clip ? "Clip" : "Song"). \(item.bytes.asSize)") {
            Image(systemName: item.kind == .clip ? "film" : "music.note").foregroundStyle(Theme.soft).frame(width: 107, height: 40).background(Theme.deck, in: RoundedRectangle(cornerRadius: 3))
        } extra: { EmptyView() } menu: { menu }
    }
}

private struct Length: View {
    let seconds: Double?

    var body: some View {
        if let seconds { Text(clock(seconds)).font(Theme.digits(17)).foregroundStyle(Theme.soft) }
    }
}

/// Three dots with a menu under them.
private struct DotsMenu<Actions: View>: View {
    private let name: String
    private let height: CGFloat
    private let actions: Actions

    init(_ name: String, height: CGFloat = 28, @ViewBuilder actions: () -> Actions) {
        self.name = name
        self.height = height
        self.actions = actions()
    }

    var body: some View {
        Menu { actions } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: height, height: height)
                .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.edge))
                .contentShape(Rectangle())
        }
        .plainMenu()
        .fixedSize()
        .help(name)
        .accessibilityLabel(name)
    }
}

// MARK: - The project menu in the other rooms

/// Which project you are working in, with a way to another one or to a new one.
struct ProjectMenu: View {
    let model: ProjectsModel
    /// Earlier recordings can be directed, but nothing new goes in there.
    var hasEarlier = false
    var height: CGFloat = 32
    @State private var isNaming = false

    var body: some View {
        let now = hasEarlier ? model.current : model.target
        Menu {
            if !model.all.isEmpty || hasEarlier && model.earlier != nil {
                Picker("Project", selection: Binding(get: { now }, set: { if let project = $0 { model.use(project) } })) {
                    ForEach(model.sorted) { item in Text(item.project.name).tag(Project?.some(item.project)) }
                    if hasEarlier, let earlier = model.earlier { Text(earlier.project.name).tag(Project?.some(earlier.project)) }
                }
                .pickerStyle(.inline).labelsHidden()
                Divider()
            }
            Button("New project…") { isNaming = true }
        } label: {
            MenuFace(text: now?.name ?? "Choose a project", height: height)
        }
        .plainMenu()
        .disabled(model.busy != nil || model.inUse != nil || !model.isReady)
        .help("The project you are working in")
        .accessibilityLabel("Project")
        .sheet(isPresented: $isNaming) { NameSheet(title: "A new project", button: "Make the project") { _ = model.make($0) } }
    }
}

// MARK: - In words

private func count(_ number: Int, _ one: String, _ more: String) -> String { "\(number) \(number == 1 ? one : more)" }
private func day(_ date: Date) -> String { date.formatted(date: .long, time: .shortened) }
private func show(_ file: URL) { NSWorkspace.shared.activateFileViewerSelecting([file]) }

private func about(_ contents: ProjectContents) -> String {
    let wide = contents.finished(.wide).count, tall = contents.finished(.tall).count
    let parts = [contents.recordings.isEmpty ? nil : count(contents.recordings.count, "recording", "recordings"),
                 wide == 0 ? nil : "\(wide) full size", tall == 0 ? nil : count(tall, "short", "shorts"),
                 contents.packages.isEmpty ? nil : "\(contents.packages.count) ready to post"].compactMap { $0 }
    return parts.isEmpty ? "Nothing in it yet" : parts.joined(separator: ", ")
}
