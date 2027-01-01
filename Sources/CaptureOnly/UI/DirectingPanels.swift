import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Notes

/// What Claude did, and what you think of it.
struct NotesPanel: View {
    let model: DirectingModel
    private let quick = ["Get to the point faster", "More of the demo", "More of my face", "Make it calmer"]

    var body: some View {
        if model.exported != nil { finished }
        if !model.claudeReady {
            ConnectFirst(connect: model.goToSettings).padding(18)
            Hairline()
        }
        editor
        notes
        if model.video?.format == .wide, !model.needsFirstCut { shorts }
        if !model.rules.isEmpty { taste }
        if model.claudeReady { YourClaude(way: model.claude.way, settings: model.goToSettings) }
    }

    private var finished: some View {
        Block("Your video is ready") {
            StatusLight(name: "Done", state: .ready)
        } content: {
            Text(model.exportedPlace + (model.isExportPrivate ? ", and only you can open it." : ".")).small()
            HStack(spacing: 8) {
                Button("Show in Finder") { model.showExported() }.buttonStyle(CommandButton())
                if model.timeline?.chapterList != nil { CopyChapters(model: model) }
            }
        }
    }

    @ViewBuilder
    private var editor: some View {
        if model.work == nil, let cut = model.cut {
            Block(cut.isRough ? "Everything you said" : (cut.byHand ? "Cut \(cut.id), by you" : "Claude on cut \(cut.id)")) {
                Text(cut.said).font(.system(size: 14)).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !cut.ask.isEmpty {
                    Text(cut.ask).foregroundStyle(Theme.ice).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if !cut.fixes.isEmpty {
                    Text("The Mac misheard some words: \(cut.fixesInWords). Say so in a note if that's wrong.").small().textSelection(.enabled)
                }
                if model.needsFirstCut {
                    Button("Let Claude make the first cut") { model.makeFirstCut() }.buttonStyle(CommandButton())
                        .disabled(!model.claudeReady || model.isBusy)
                        .padding(.top, 2)
                }
            }
        }
    }

    private var notes: some View {
        @Bindable var model = model
        return Block("What do you think?") {
            ForEach(model.notes, id: \.self) { note in
                HStack(alignment: .top, spacing: 8) {
                    Text(note).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { model.removeNote(note) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(4).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(Theme.soft).help("Remove this note").accessibilityLabel("Remove this note")
                }
                .padding(.leading, 11)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.ice).frame(width: 2) }
            }
            TextField("Say it like you'd say it to a person. The opening is slow, and I sound too serious.", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .padding(11)
                .field()
            WrappingRow {
                ForEach(quick, id: \.self) { text in Button(text) { model.addNote(text) }.buttonStyle(LineButton()) }
            }
            HStack(spacing: 12) {
                Button("Make the next cut") { model.makeNextCut() }
                    .buttonStyle(CommandButton())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!model.claudeReady || !model.hasNotes || model.isBusy)
                Text(model.claudeReady ? "or Command and Return" : "Connect Claude first").small()
            }
            .padding(.top, 2)
        }
    }

    private var shorts: some View {
        Block("Shorts from this video") {
            Text("Claude looks for the moments that work by themselves, and cuts each one as a short.").small()
            Button("Find shorts") { model.findShorts() }.buttonStyle(LineButton()).disabled(!model.claudeReady || model.isBusy)
        }
    }

    private var taste: some View {
        Block("Your taste, so far") {
            ForEach(model.rules, id: \.self) { rule in
                HStack(alignment: .firstTextBaseline) {
                    Text(rule).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Forget") { model.forget(rule) }.buttonStyle(.plain).foregroundStyle(Theme.soft).font(.system(size: 12))
                }
            }
        }
    }
}

/// Copies the parts of the video with their times, the way YouTube wants them.
private struct CopyChapters: View {
    let model: DirectingModel
    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : "Copy YouTube chapters") {
            model.copyChapters()
            copied = true
        }
        .buttonStyle(LineButton())
        .help("Paste them in the description of your video on YouTube")
        .onChange(of: model.timeline?.chapterList) { copied = false }
    }
}

// MARK: - The moment under the player

/// Small changes that you make yourself, to the moment you are looking at.
struct MomentPanel: View {
    let model: DirectingModel

    var body: some View {
        if let moment = model.moment {
            Group {
                words(moment.line)
                if !moment.line.isClip { picture(moment.shot, moment.line) }
                trim(moment.shot)
                if !moment.line.isClip { signs(moment.shot) }
                order(moment.index)
            }
            .disabled(model.isBusy)
        }
        if !model.leftOut.isEmpty { leftOut }
    }

    private func words(_ line: TakeLine) -> some View {
        Block("This moment") {
            if let start = model.timeline?.shots.first(where: { $0.line.id == line.id })?.start, let end = model.timeline?.shots.last(where: { $0.line.id == line.id })?.end {
                Text("\(clock(start)) to \(clock(end))").font(Theme.digits(14)).foregroundStyle(Theme.soft)
            }
        } content: {
            if line.isClip || line.isSilent {
                Text(model.clips.first { $0.id == line.id }?.name ?? line.label).font(.system(size: 14))
            } else {
                SavingField("What you say here", text: line.text, lines: 6) { model.setWords(of: line.id, to: $0) }.id(line.id)
                Text("Put a word right that the Mac misheard. It changes the captions, never your voice.").small()
            }
        }
    }

    private func picture(_ shot: Shot, _ line: TakeLine) -> some View {
        Block("Picture") {
            if model.hasFace {
                HStack(spacing: 8) {
                    ForEach([ShotLayout.screen, .split, .face, .alone], id: \.self) { layout in
                        LayoutChoice(layout: layout, format: model.video?.format ?? .wide, isOn: shot.layout == layout) { model.setLayout(layout) }
                    }
                }
            }
            if line.isDemo, shot.layout != .face || !model.hasFace {
                Toggle("Go in close on what you show", isOn: Binding(get: { shot.zoom }, set: { model.setZoom($0) })).toggleStyle(LineSwitch())
            }
            if let cover = model.cut?.usableBroll.first(where: { $0.line == line.id && $0.use }) {
                HStack(spacing: 10) {
                    Text(cover.clip.isEmpty ? "A picture covers this moment." : "Your clip covers this moment.").small()
                    Spacer(minLength: 0)
                    Button("Take it off") { if cover.clip.isEmpty { model.toggleUse(cover) } else { model.uncover(line.id) } }.buttonStyle(LineButton())
                }
            }
        }
    }

    private func trim(_ shot: Shot) -> some View {
        Block("Start and end") {
            side("Start", .start, taken: shot.head, back: -0.1, on: 0.1)
            side("End", .end, taken: shot.tail, back: 0.1, on: -0.1)
        }
    }

    private func side(_ name: String, _ side: DirectingModel.Side, taken: Double, back: Double, on: Double) -> some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(Theme.soft).frame(width: 36, alignment: .leading)
            Button { model.nudge(side, by: back) } label: { Image(systemName: "chevron.left") }.buttonStyle(LineButton(isSquare: true))
                .help("\(name) a little earlier").accessibilityLabel("\(name) a little earlier")
            Button { model.nudge(side, by: on) } label: { Image(systemName: "chevron.right") }.buttonStyle(LineButton(isSquare: true))
                .help("\(name) a little later").accessibilityLabel("\(name) a little later")
            Button("\(name) here") { model.trimHere(side) }.buttonStyle(LineButton()).help("\(name) this moment where the player is")
            Spacer(minLength: 0)
            if abs(taken) > 0.04 {
                Text(String(format: "%@%.1f s", taken > 0 ? "−" : "+", abs(taken))).font(Theme.digits(14)).foregroundStyle(Theme.ice)
                    .help(taken > 0 ? "Taken off" : "Added")
            }
        }
    }

    private func signs(_ shot: Shot) -> some View {
        Block("Words on screen") {
            named("Title", SavingField("Shows for three seconds", text: shot.title) { model.setTitle($0, of: shot.line) }).id("title \(shot.line)")
            if model.video?.format == .wide {
                named("Chapter", SavingField("A new part starts here", text: shot.chapter) { model.setChapter($0, of: shot.line) }).id("chapter \(shot.line)")
                if model.timeline?.chapterList != nil { CopyChapters(model: model) }
            }
        }
    }

    /// So you still know which is which when both are filled in.
    private func named(_ name: String, _ field: some View) -> some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(Theme.soft).frame(width: 52, alignment: .leading)
            field.accessibilityLabel(name)
        }
    }

    private func order(_ index: Int) -> some View {
        Block("Place in the cut") {
            HStack(spacing: 8) {
                Button("Earlier") { model.move(by: -1) }.buttonStyle(LineButton()).disabled(index == 0)
                Button("Later") { model.move(by: 1) }.buttonStyle(LineButton()).disabled(index + 1 >= (model.cut?.shots.count ?? 0))
                Spacer(minLength: 0)
                Button("Cut it out") { model.cutOut() }.buttonStyle(LineButton(ink: Theme.red)).disabled((model.cut?.shots.count ?? 0) < 2)
            }
        }
    }

    private var leftOut: some View {
        Block("Left out of this cut") {
            Text("\(model.leftOut.count)").font(Theme.digits(14)).foregroundStyle(Theme.soft)
        } content: {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(model.leftOut) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(line.label).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Put back") { model.putBack(line) }.buttonStyle(LineButton()).disabled(model.isBusy)
                    }
                }
            }
        }
    }
}

/// One way to arrange the picture, with a small drawing of it. The drawing uses the same places as
/// the video itself.
private struct LayoutChoice: View {
    let layout: ShotLayout
    let format: VideoFormat
    let isOn: Bool
    let choose: () -> Void

    private var name: String {
        switch layout {
        case .screen: "Screen"
        case .split: "Both"
        case .face: "You"
        case .alone: "No face"
        }
    }

    private var about: String {
        switch layout {
        case .screen: "The screen, with you in a small box"
        case .split: format == .wide ? "The screen and you, side by side" : "The screen above, you below"
        case .face: "Only you"
        case .alone: "Only the screen"
        }
    }

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                drawing
                Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(isOn ? Theme.white : Theme.soft).lineLimit(1)
            }
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(isOn ? Theme.ice.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: Theme.corner))
            .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(isOn ? Theme.ice : Theme.edge))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(about)
        .accessibilityLabel(about)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var drawing: some View {
        let scale = (format == .wide ? 27 : 40) / format.size.height
        let whole = CGRect(x: 0, y: 0, width: format.size.width * scale, height: format.size.height * scale)
        let stage = Stage.of(RenderShot(line: TakeLine(id: "p1", start: 0, end: 1, words: [], clicks: []), layout: layout, start: 0, end: 1), in: format)
        func part(_ rect: CGRect, _ colour: Color) -> some View {
            let small = rect.applying(CGAffineTransform(scaleX: scale, y: scale)).intersection(whole.insetBy(dx: 2.5, dy: 2.5))
            return RoundedRectangle(cornerRadius: 1).fill(colour).frame(width: small.width, height: small.height).offset(x: small.minX, y: small.minY)
        }
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 2).strokeBorder(isOn ? Theme.ice : Theme.dim)
            if layout != .face { part(stage.pane.insetBy(dx: layout == .split ? 20 : 0, dy: 0), Theme.white.opacity(0.3)) }
            if stage.shown > 0 { part(stage.face, Theme.ice) }
        }
        .frame(width: whole.width, height: whole.height)
    }
}

// MARK: - Pictures

/// Ideas from Claude, and your own clips.
struct PicturesPanel: View {
    let model: DirectingModel
    @State private var isPicking = false
    /// The shot that the picked clip is for, or nil when it is for none yet.
    @State private var target: Broll?

    var body: some View {
        ideas
        clips
    }

    private func pick(for idea: Broll?) {
        target = idea
        isPicking = true
    }

    private var ideas: some View {
        let items = (model.cut?.usableBroll ?? []).filter(\.clip.isEmpty)
        return Block("Ideas from Claude") {
            Button(items.isEmpty ? "Pitch me some" : "Pitch different ones") { model.pitchBroll() }
                .buttonStyle(LineButton()).disabled(!model.claudeReady || model.isBusy)
        } content: {
            if items.isEmpty { Text("Pictures that cover a line while your voice carries on. Claude pitches them with a cut.").small() }
            ForEach(items) { item in idea(item) }
        }
    }

    private func idea(_ item: Broll) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Caps(item.label, Theme.ice)
                Spacer()
                if item.use { StatusLight(name: "In the video", state: .ready) }
            }
            Text(item.idea).fixedSize(horizontal: false, vertical: true)
            if let line = model.lines.first(where: { $0.id == item.line }) { Text("Over “\(CutCheck.plain(line.label, limit: 90))”").small() }
            HStack(spacing: 8) {
                Button("Watch") { model.watch(item) }.buttonStyle(LineButton())
                Button(item.use ? "Take it out" : "Use it") { model.toggleUse(item) }.buttonStyle(LineButton())
                if item.kind == .film, model.clips.isEmpty {
                    Button("Add your clip") { pick(for: item) }.buttonStyle(LineButton())
                } else if item.kind == .film {
                    Menu("Your clip") {
                        ForEach(model.clips) { clip in Button(clip.name) { model.cover(item.line, with: clip) } }
                        Divider()
                        Button("Pick a new file") { pick(for: item) }
                    }
                    .menuStyle(.button).buttonStyle(LineButton()).menuIndicator(.hidden).fixedSize()
                }
            }
            .disabled(model.isBusy)
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(item.use ? Theme.ice.opacity(0.6) : Theme.line))
    }

    private var clips: some View {
        Block("Your own clips") {
            if model.adding > 0 { ProgressView().controlSize(.small) }
        } content: {
            Button { pick(for: nil) } label: {
                VStack(spacing: 4) {
                    Text("Drop a video on the window").font(.system(size: 13, weight: .medium))
                    Text("or click here to pick one").small()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.edge, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: true) { picked in
                if case .success(let files) = picked { model.add(files, for: target) }
            }
            ForEach(model.clips) { clip in ClipRow(model: model, clip: clip).id(clip.id) }
            Text("The app plays its own copy, so your original stays as it is. Claude only knows what you write about a clip.").small()
        }
    }
}

private struct ClipRow: View {
    let model: DirectingModel
    let clip: Clip
    @State private var picture: CGImage?
    @State private var isRemoving = false

    var body: some View {
        let isThere = model.isThere(clip)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 11) {
                Group {
                    if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() } else { Theme.raised }
                }
                .frame(width: 78, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 3))
                VStack(alignment: .leading, spacing: 3) {
                    Text((clip.file as NSString).deletingPathExtension).lineLimit(1).truncationMode(.middle)
                    Text(isThere ? "\(clock(clip.seconds)), \(clip.hasSound ? "with sound" : "no sound")" : "The copy is gone. Add the clip again.").small(isThere ? Theme.soft : Theme.amber)
                }
                Spacer(minLength: 0)
                Button { isRemoving = true } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).padding(5).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Theme.soft).help("Take this clip out").accessibilityLabel("Take this clip out")
                    .confirmationDialog("Take this clip out of your videos?", isPresented: $isRemoving) {
                        Button("Take it out", role: .destructive) { model.remove(clip) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The file itself stays. You can undo this.")
                    }
            }
            SavingField("What do we see in it?", text: clip.about, lines: 3) { model.describe(clip, as: $0) }
            HStack(spacing: 8) {
                Button("Over this moment") { if let line = model.moment?.line.id { model.cover(line, with: clip) } }
                    .disabled(model.moment?.line.isClip != false)
                    .help("Shows it while your voice carries on")
                Button("After this moment") { model.playNext(clip) }.help("Plays it by itself, with its own sound")
            }
            .buttonStyle(LineButton(isWide: true))
            .disabled(model.isBusy || !isThere)
        }
        .padding(12)
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.line))
        .task {
            if let file = model.project.flatMap({ OwnFiles.find(clip.file, .clip, in: $0) }) { picture = await RecordingLook.picture(from: file, at: min(1, clip.seconds / 2)) }
        }
    }
}

// MARK: - Style

/// How the words look, and what you hear under your voice.
struct StylePanel: View {
    let model: DirectingModel
    @State private var isPicking = false

    var body: some View {
        captions
        titles
        colour
        if model.video?.format == .wide { you }
        music
        sounds
    }

    private func change(_ body: (inout Look) -> Void) {
        var look = model.look
        body(&look)
        model.setLook(look)
    }

    private func bind(_ value: WritableKeyPath<Look, Bool> & Sendable) -> Binding<Bool> {
        Binding(get: { model.look[keyPath: value] }, set: { new in change { $0[keyPath: value] = new } })
    }

    private var captions: some View {
        Block("Captions") {
            Toggle("Show the captions", isOn: Binding(get: { model.video?.captions ?? true }, set: { model.setCaptions($0) })).toggleStyle(LineSwitch())
            Menu {
                fonts(Lettering.own)
                Section("Good on video") { fonts(Lettering.installed) }
                Menu("All fonts on this Mac") { fonts(Lettering.families) }
            } label: {
                MenuFace(text: Lettering.name(of: model.look.font))
            }
            .plainMenu()
            .accessibilityLabel("Font")
            Choices("How they look", Look.Captions.allCases.map { ($0, $0.name) }, now: model.look.captions) { new in change { $0.captions = new } }
            HStack(spacing: 12) {
                Text("Size").foregroundStyle(Theme.soft)
                Fader(name: "Size of the captions", value: model.look.size, range: Look.sizes) { new in change { $0.size = new } }
            }
            Toggle("Capitals", isOn: bind(\.capitals)).toggleStyle(LineSwitch())
        }
    }

    private func fonts(_ list: [Lettering.Choice]) -> some View {
        ForEach(list) { font in
            Toggle(font.name, isOn: Binding(get: { model.look.font == font.id }, set: { _ in change { $0.font = font.id } }))
        }
    }

    private var titles: some View {
        Block("Titles") {
            Choices("How titles look", Look.Titles.allCases.map { ($0, $0.name) }, now: model.look.titles) { new in change { $0.titles = new } }
            Toggle("Same font as the captions", isOn: bind(\.titlesMatch)).toggleStyle(LineSwitch())
        }
    }

    private var colour: some View {
        Block("Colour") {
            HStack(spacing: 16) {
                ForEach(Look.Accent.allCases) { accent in
                    let isOn = accent == model.look.accent, rgb = accent.rgb
                    Button { change { $0.accent = accent } } label: {
                        Circle().fill(Color(red: rgb.0, green: rgb.1, blue: rgb.2)).frame(width: 20, height: 20)
                            .padding(4)
                            .overlay { if isOn { Circle().strokeBorder(Theme.white, lineWidth: 1.5) } }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(accent.name).accessibilityLabel(accent.name)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private var you: some View {
        Block("Your name in the video") {
            SavingField("Your name", text: model.look.name) { new in change { $0.name = new } }
            SavingField("What you do", text: model.look.role) { new in change { $0.role = new } }
            Text("It comes up once, at the first calm moment.").small()
        }
    }

    private var music: some View {
        let now = model.video?.music, own = model.ownMusic
        return Block("Music in this video") {
            Menu {
                Picker("Music", selection: Binding(get: { now?.track }, set: { model.setMusic($0) })) {
                    Text("No music").tag(String?.none)
                    Section("Comes with \(Brand.name)") {
                        ForEach(Bed.all) { bed in Text("\(bed.name). \(bed.about)").tag(String?.some(bed.id)) }
                    }
                    if !own.isEmpty {
                        Section("Yours") { ForEach(own, id: \.self) { name in Text((name as NSString).deletingPathExtension).tag(String?.some(name)) } }
                    }
                }
                .pickerStyle(.inline).labelsHidden()
                if !model.otherMusic.isEmpty {
                    Menu("From your other projects") {
                        ForEach(model.otherMusic, id: \.self) { song in Button(song.deletingPathExtension().lastPathComponent) { model.add([song]) } }
                    }
                }
                Divider()
                Button("Add a song") { isPicking = true }
            } label: {
                MenuFace(text: now.map { Bed.named($0.track)?.name ?? ($0.track as NSString).deletingPathExtension } ?? "No music")
            }
            .plainMenu()
            .accessibilityLabel("Music")
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.audio]) { picked in
                if case .success(let file) = picked { model.add([file]) }
            }
            if let now {
                HStack(spacing: 12) {
                    Text("Loudness").foregroundStyle(Theme.soft)
                    Fader(name: "Loudness of the music", value: now.loudness, range: 0...1) { model.setMusic(loudness: $0) }
                }
                Text(Bed.named(now.track) == nil ? "It goes down by itself while you talk. Only use songs you may use: YouTube can block a video over one."
                    : "It goes down by itself while you talk. It was made for this app, so nobody can claim it.").small()
            }
        }
    }

    private var sounds: some View {
        Block("Soft sounds") {
            Toggle("With titles, pictures and clicks", isOn: bind(\.sounds)).toggleStyle(LineSwitch())
        }
    }
}
