@preconcurrency import AVFoundation
import AppKit
import SwiftUI

/// The Directing room at work: the picture and the script in the middle, the tools on the right,
/// and the whole cut along the bottom.
struct DirectingDesk<Rooms: View>: View {
    let model: DirectingModel
    let rooms: Rooms
    @State private var tool: DirectingTool
    @State private var isDropping = false
    /// The space bar and the arrows work while the picture has the focus, so not while you type.
    @FocusState private var onPicture: Bool

    init(model: DirectingModel, rooms: Rooms, tool: DirectingTool) {
        self.model = model
        self.rooms = rooms
        _tool = State(initialValue: tool)
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Hairline()
            HStack(spacing: 0) {
                CutStage(model: model, onPicture: $onPicture)
                Hairline(isUpright: true)
                side
            }
            Hairline()
            Transport(model: model) { onPicture = true }
        }
        .dropDestination(for: URL.self) { files, _ in
            let kinds = files.map(OwnFiles.kind(of:))
            tool = kinds.contains(.music) && !kinds.contains(.clip) ? .style : .pictures
            model.add(files)
            return !files.isEmpty
        } isTargeted: { isDropping = $0 }
        .overlay { if isDropping { dropSign } }
        .onChange(of: model.exported) { _, now in if now != nil { tool = .notes } }
        // Command and V brings Claude's answer in too, so the note field can't be in the way.
        .onChange(of: model.work) { _, now in if now != nil { onPicture = true } }
        .pasteDestination(for: String.self) { model.claude.paste($0.joined(separator: "\n")) }
        .onAppear { onPicture = true }
    }

    private var bar: some View {
        HStack(spacing: 14) {
            rooms
            Button { model.close() } label: { Label("Recordings", systemImage: "chevron.left") }.buttonStyle(LineButton())
            Hairline(isUpright: true).frame(height: 20)
            VideoTabs(model: model)
            HStack(spacing: 6) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canUndo || model.isBusy)
                    .help("Undo your last change").accessibilityLabel("Undo")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo || model.isBusy)
                    .help("Do it again").accessibilityLabel("Redo")
            }
            .buttonStyle(LineButton(isSquare: true))
            ExportControl(model: model)
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
    }

    private var side: some View {
        VStack(spacing: 0) {
            Tabs(DirectingTool.allCases, now: tool, name: \.rawValue) { tool = $0 }
            Hairline()
            SidePanel(model: model) {
                switch tool {
                case .notes: NotesPanel(model: model)
                case .moment: MomentPanel(model: model)
                case .pictures: PicturesPanel(model: model)
                case .style: StylePanel(model: model)
                }
            }
        }
        .frame(width: 372)
        .background(Theme.deck)
    }

    private var dropSign: some View {
        ZStack {
            Theme.void.opacity(0.82)
            VStack(spacing: 10) {
                Text("Drop your clip or song").font(.system(size: 24, weight: .semibold))
                Text("The app makes its own copy. The original stays as it is.").foregroundStyle(Theme.soft)
            }
            CornerMarks(length: 26).stroke(Theme.ice, lineWidth: 2).padding(34)
        }
        .allowsHitTesting(false)
    }
}

extension DirectingModel.Work {
    /// What Claude is doing for you, in words.
    var words: String {
        switch self {
        case .cutting: "The next cut is on its way. You can keep watching this one."
        case .pitching: "Thinking of pictures for this cut."
        case .findingShorts: "Looking for the moments that work by themselves."
        case .writing: "Your texts are on their way. You can choose the thumbnail meanwhile."
        }
    }
}

/// The panel on the right: what you came for, and above it what happens with your question to Claude.
struct SidePanel<Content: View>: View {
    let model: DirectingModel
    @ViewBuilder let content: Content

    var body: some View {
        if let work = model.work { WaitingCard(claude: model.claude, doing: work.words) { model.stopAsking() } }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let problem = model.problem { ProblemNote(text: problem) { model.dismissProblem() }.padding(18) }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }
}

// MARK: - The videos

/// Every video that you make from this recording.
struct VideoTabs: View {
    let model: DirectingModel
    /// Shows the button for another one.
    var canAdd = true
    @State private var target: Video?
    @State private var isRenaming = false
    @State private var isRemoving = false
    @State private var name = ""

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 2) {
                tabs()
                if canAdd { more }
            }
            HStack(spacing: 2) {
                tabs(isTight: true)
                if canAdd { more }
            }
            HStack(spacing: 2) {
                scrolling
                if canAdd { more }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("What do you call this video?", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("Save") { if let target { model.rename(video: target.id, to: name) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Remove “\(target?.name ?? "")” and its cuts?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive) { if let target { model.remove(video: target.id) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your recording and any finished video in Finder stay. You can undo this.")
        }
    }

    private func tabs(isTight: Bool = false) -> some View {
        ForEach(model.videos) { tab($0, isTight: isTight).id($0.id).layoutPriority($0.id == model.video?.id ? 1 : 0) }
    }

    /// With far more tabs than there is room for, the rest fade out at the edge.
    private var scrolling: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) { HStack(spacing: 2) { tabs() }.padding(.trailing, 28) }
                .scrollIndicators(.never)
                .mask {
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                    }
                }
                .onChange(of: model.video?.id) { _, now in if let now { withAnimation { reader.scrollTo(now) } } }
                .onAppear { if let now = model.video?.id { reader.scrollTo(now) } }
        }
    }

    /// In a tight spot the video you are on keeps its name, and the others show how theirs starts.
    private func tab(_ video: Video, isTight: Bool) -> some View {
        let isOn = video.id == model.video?.id
        return HStack(spacing: 8) {
            Button { model.show(video: video.id) } label: {
                HStack(spacing: 8) {
                    FormatSign(format: video.format, height: video.format == .wide ? 10 : 14)
                    Text(CutCheck.plain(video.name, limit: 26)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        .frame(minWidth: isTight && !isOn ? 60 : nil, idealWidth: isTight ? 76 : nil, alignment: .leading).fixedSize(horizontal: !isTight, vertical: true)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.exportProgress != nil)
            .help(video.name)
            if isOn {
                Menu {
                    Button("Rename") {
                        target = video
                        name = video.name
                        isRenaming = true
                    }
                    Button("Remove", role: .destructive) {
                        target = video
                        isRemoving = true
                    }
                    .disabled(model.videos.count < 2 || model.isBusy)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.soft).frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .plainMenu()
                .accessibilityLabel("Rename or remove this video")
            }
        }
        .foregroundStyle(isOn ? Theme.white : Theme.soft)
        .padding(.horizontal, 10)
        .frame(height: 46)
        .overlay(alignment: .bottom) { if isOn { Rectangle().fill(Theme.ice).frame(height: 2) } }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var more: some View {
        Menu {
            Section("Another video from this recording") {
                Button("Full-size video") { model.addVideo(.wide) }
                Button("Short") { model.addVideo(.tall) }
            }
            if model.video?.format == .wide {
                Button("Let Claude find shorts in this one") { model.findShorts() }.disabled(!model.claudeReady)
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.edge))
                .contentShape(Rectangle())
        }
        .plainMenu()
        .disabled(model.isBusy)
        .padding(.leading, 8)
        .help("Another video from this recording")
        .accessibilityLabel("Another video from this recording")
    }
}

/// Makes the video, and goes on to what you need to post it.
private struct ExportControl: View {
    let model: DirectingModel

    var body: some View {
        if !model.needsFirstCut || model.video?.made != nil || model.video?.post != nil {
            Button("Get ready to post") { model.posting.open() }.buttonStyle(LineButton()).help("The thumbnails and the texts for this video, in one folder")
        }
        if let done = model.exportProgress {
            ExportProgress(model: model, done: done)
        } else {
            MakeButton(model: model, name: "Make the video") { model.export() }.disabled(model.timeline == nil || model.isBusy)
        }
    }
}

struct ExportProgress: View {
    let model: DirectingModel
    let done: Double

    var body: some View {
        HStack(spacing: 12) {
            LineProgress(done: done).frame(width: 90)
            Text("\(Int(done * 100))%").font(Theme.digits(15)).frame(width: 40, alignment: .trailing)
            Button("Stop") { model.cancelExport() }.buttonStyle(LineButton())
        }
        .help("Making your video")
    }
}

/// A button that makes the video. It asks first when there is a shot that you still have to film.
struct MakeButton: View {
    let model: DirectingModel
    let name: String
    var isNext = true
    let make: () -> Void
    @State private var isAsking = false

    var body: some View {
        NextButton(name, isNext: isNext) { if model.toFilm.isEmpty || model.isMade { make() } else { isAsking = true } }
            .confirmationDialog("You said yes to a shot you still have to film", isPresented: $isAsking) {
                Button("Make it without that shot", action: make)
                Button("Not yet", role: .cancel) {}
            } message: {
                Text("Add your clip under Pictures, or go on without it. The video then shows your normal picture there.")
            }
    }
}

// MARK: - The picture

/// The picture as big as it fits, with the script under it or next to it.
private struct CutStage: View {
    let model: DirectingModel
    let onPicture: FocusState<Bool>.Binding

    var body: some View {
        GeometryReader { area in
            let room = CGSize(width: max(200, area.size.width - 48), height: max(200, area.size.height - 44))
            Group {
                if model.video?.format == .tall {
                    HStack(alignment: .top, spacing: 28) {
                        CutPlayer(model: model, onPicture: onPicture).frame(width: room.height * 9 / 16, height: room.height)
                        script.frame(maxWidth: 460)
                    }
                } else {
                    let width = min(room.width, max(200, room.height - 116) * 16 / 9)
                    VStack(spacing: 10) {
                        CutPlayer(model: model, onPicture: onPicture).frame(width: width, height: width * 9 / 16)
                        script.frame(width: width)
                    }
                }
            }
            .padding(.vertical, 22)
            .padding(.horizontal, 24)
            .frame(width: area.size.width, height: area.size.height, alignment: .top)
        }
    }

    private var script: some View {
        Script(model: model) { t in
            model.pause()
            model.seek(to: t)
            onPicture.wrappedValue = true
        }
    }
}

private struct CutPlayer: View {
    let model: DirectingModel
    let onPicture: FocusState<Bool>.Binding
    @State private var isUnderPointer = false

    var body: some View {
        PlayerSurface(player: model.player)
            .background(.black)
            .overlay {
                if model.timeline == nil {
                    ProgressView().controlSize(.small)
                } else if !model.isPlaying, isUnderPointer {
                    Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(Theme.white)
                        .frame(width: 66, height: 66).background(Theme.void.opacity(0.6), in: Circle())
                        .overlay(Circle().strokeBorder(Theme.white.opacity(0.7), lineWidth: 1.5))
                }
            }
            .overlay(Rectangle().strokeBorder(Theme.line))
            .overlay { CornerMarks(length: 12).stroke(Theme.edge, lineWidth: 1.5).padding(-8) }
            .contentShape(Rectangle())
            .onHover { isUnderPointer = $0 }
            .focusable()
            .focused(onPicture)
            .focusEffectDisabled()
            .onKeyPress(.space) { model.togglePlay(); return .handled }
            .onKeyPress(.leftArrow) { model.seek(to: model.time - 1); return .handled }
            .onKeyPress(.rightArrow) { model.seek(to: model.time + 1); return .handled }
            .onKeyPress(.upArrow) { model.jump(-1); return .handled }
            .onKeyPress(.downArrow) { model.jump(1); return .handled }
            .onTapGesture {
                onPicture.wrappedValue = true
                model.togglePlay()
            }
            .accessibilityElement()
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.togglePlay() }
    }
}

private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> Host { Host(player: player) }
    func updateNSView(_ view: Host, context: Context) {}

    final class Host: NSView {
        private let picture = AVPlayerLayer()

        init(player: AVPlayer) {
            super.init(frame: .zero)
            wantsLayer = true
            picture.player = player
            picture.videoGravity = .resizeAspect
            layer?.addSublayer(picture)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            picture.frame = bounds
            CATransaction.commit()
        }
    }
}

/// What you say in this cut, line by line. Click a line to go there.
private struct Script: View {
    let model: DirectingModel
    let go: (Double) -> Void
    private static let edge: CGFloat = 14

    private struct Row: Identifiable {
        var id: String
        var start: Double
        var text: String
        /// What covers this line, or nil.
        var sign: String?
    }

    private var rows: [Row] {
        (model.timeline?.shots ?? []).filter { !$0.continues }.map { shot in
            let sign: String? = switch shot.broll?.kind {
            case .graphic: "sparkles.rectangle.stack"
            case .closeup: "plus.magnifyingglass"
            case .film: "film"
            case nil: shot.line.isClip ? "film" : nil
            }
            return Row(id: shot.line.id, start: shot.start, text: model.clips.first { $0.id == shot.line.id }?.name ?? shot.line.label, sign: sign)
        }
    }

    var body: some View {
        let now = model.currentShot?.line.id
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        Button { go(row.start) } label: { label(row, isOn: row.id == now) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(row.id == now ? .isSelected : [])
                            .id(row.id)
                    }
                }
            }
            .scrollIndicators(.never)
            .contentMargins(.vertical, Self.edge, for: .scrollContent)
            // Lines that are only half in view fade out, instead of being cut through.
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: Self.edge)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.edge)
                }
            }
            .onChange(of: now) { _, id in if let id { withAnimation(.easeOut(duration: 0.25)) { reader.scrollTo(id, anchor: .center) } } }
            .onAppear { if let now { reader.scrollTo(now, anchor: .center) } }
        }
        .accessibilityLabel("What you say in this cut")
    }

    private func label(_ row: Row, isOn: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(clock(row.start)).font(Theme.digits(14)).foregroundStyle(isOn ? Theme.ice : Theme.dim).frame(width: 40, alignment: .leading)
            Text(row.text).foregroundStyle(isOn ? Theme.white : Theme.soft).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let sign = row.sign { Image(systemName: sign).font(.system(size: 10)).foregroundStyle(isOn ? Theme.ice : Theme.dim) }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .background(isOn ? Theme.ice.opacity(0.08) : .clear)
        .overlay(alignment: .leading) { if isOn { Rectangle().fill(Theme.ice).frame(width: 2) } }
        .contentShape(Rectangle())
    }
}

// MARK: - Along the bottom

private struct Transport: View {
    let model: DirectingModel
    /// Gives the keys back to the picture.
    let touched: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                Button {
                    model.togglePlay()
                    touched()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 13))
                        .frame(width: 34, height: 34).overlay(Circle().strokeBorder(Theme.white, lineWidth: 1.5)).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Play or pause. With the picture clicked, the space bar does this too, left and right go a second back and on, and up and down go from line to line.")
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                TimeReadout(model: model)
                CutPicker(model: model)
                Spacer(minLength: 0)
                HStack(spacing: 14) { ForEach(CutMap.Kind.allCases, id: \.self) { key($0) } }
                HStack(spacing: 8) {
                    Button { model.keepThis() } label: { Label("Keep this", systemImage: "hand.thumbsup") }.help("Tell Claude this moment works")
                    Button { model.thisDrags() } label: { Label("This drags", systemImage: "hand.thumbsdown") }.help("Tell Claude to tighten or lose this moment")
                }
                .buttonStyle(LineButton())
            }
            .disabled(model.timeline == nil)
            CutMap(model: model, touched: touched)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .background(Theme.deck)
    }

    private func key(_ kind: CutMap.Kind) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5).fill(kind.colour).frame(width: 9, height: 9)
            Text(kind.rawValue).font(.system(size: 11)).foregroundStyle(Theme.soft).lineLimit(1)
        }
        .fixedSize()
    }
}

private struct TimeReadout: View {
    let model: DirectingModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(clock(model.time)).font(Theme.digits(26))
            Text("/ \(clock(model.duration))").font(Theme.digits(17)).foregroundStyle(Theme.dim)
        }
        .lineLimit(1)
        .frame(minWidth: 112, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("At \(clock(model.time)) of \(clock(model.duration))")
    }
}

/// The cuts of this video. The last few are always there, and older ones are in a menu.
private struct CutPicker: View {
    let model: DirectingModel
    private static let shown = 5

    var body: some View {
        let cuts = model.cuts, now = model.video?.current ?? 0, older = max(0, cuts.count - Self.shown)
        HStack(spacing: 0) {
            if older > 0 {
                Menu {
                    ForEach(cuts.prefix(older).reversed()) { cut in Button("Cut \(cut.id)") { model.show(cut: cut.id - 1) } }
                } label: {
                    name(now < older ? "Cut \(now + 1)" : "Older", isOn: now < older)
                }
                .plainMenu()
                Hairline(isUpright: true)
            }
            ForEach(Array(cuts.enumerated().dropFirst(older)), id: \.offset) { index, cut in
                Button { model.show(cut: index) } label: {
                    HStack(spacing: 5) {
                        name("Cut \(cut.id)", isOn: index == now, sign: cut.byHand ? "pencil" : nil)
                    }
                }
                .buttonStyle(.plain)
                .help(cut.byHand ? "Changed by you" : (cut.isRough ? "Everything you said" : "Made by Claude"))
                .accessibilityAddTraits(index == now ? .isSelected : [])
                if index + 1 < cuts.count { Hairline(isUpright: true) }
            }
        }
        .fixedSize()
        .frame(height: 28)
        .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.edge))
        .disabled(model.exportProgress != nil)
    }

    private func name(_ text: String, isOn: Bool, sign: String? = nil) -> some View {
        HStack(spacing: 5) {
            Text(text)
            if let sign { Image(systemName: sign).font(.system(size: 9, weight: .semibold)) }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(isOn ? Theme.ice : Theme.soft)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(isOn ? Theme.ice.opacity(0.15) : .clear)
        .contentShape(Rectangle())
    }
}

/// The whole cut at a glance, with its chapters. Click or drag to go somewhere.
private struct CutMap: View {
    enum Kind: String, CaseIterable {
        case you = "You"
        case screen = "Screen"
        case picture = "Pictures"
        case clip = "Your clips"

        var colour: Color {
            switch self {
            case .you: Color(red: 0.8, green: 0.81, blue: 0.86)
            case .screen: Color(red: 0.22, green: 0.38, blue: 0.51)
            case .picture: Theme.ice
            case .clip: Theme.green
            }
        }

        init(_ shot: RenderShot) {
            self = !shot.clip.isEmpty ? .clip : (shot.broll != nil ? .picture : (shot.layout == .face && shot.hasFace ? .you : .screen))
        }
    }

    let model: DirectingModel
    let touched: () -> Void
    private static let blocks: CGFloat = 20, names: CGFloat = 17

    var body: some View {
        GeometryReader { bar in
            let total = max(model.duration, 0.01), width = bar.size.width
            let shots = model.timeline?.shots ?? [], chapters = model.timeline?.chapters ?? []
            ZStack(alignment: .topLeading) {
                ForEach(Kind.allCases, id: \.self) { kind in
                    Shots(places: shots.filter { Kind($0) == kind }.map { ($0.start / total, $0.end / total) })
                        .fill(kind.colour)
                        .frame(height: Self.blocks)
                        .offset(y: Self.names)
                }
                ForEach(Array(chapters.enumerated()), id: \.offset) { i, chapter in
                    let from = chapter.start / total * width, to = i + 1 < chapters.count ? chapters[i + 1].start / total * width : width
                    Rectangle().fill(Theme.edge).frame(width: 1, height: Self.names - 3).offset(x: from)
                    Text(chapter.name).font(.system(size: 10.5)).foregroundStyle(Theme.soft).fixedSize()
                        .frame(width: max(0, to - from - 12), height: Self.names - 3, alignment: .leading)
                        .clipped()
                        .offset(x: from + 6, y: -1)
                }
            }
            .accessibilityHidden(true)
            Playhead(model: model, total: total, width: bar.size.width)
        }
        .frame(height: Self.names + Self.blocks + 5)
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { bar in
                Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    model.pause()
                    model.seek(to: drag.location.x / max(bar.size.width, 1) * model.duration)
                    touched()
                })
            }
        }
    }

    /// All shots of one kind. Each place is a part of the whole cut, from 0 to 1. These are plain shapes
    /// on purpose: a Canvas needs the graphics chip, and stops the app on a virtual Mac without a real one.
    private struct Shots: Shape {
        let places: [(from: Double, to: Double)]

        func path(in map: CGRect) -> Path {
            var all = Path()
            for place in places {
                let shot = CGRect(x: place.from * map.width, y: 0, width: max(1.5, (place.to - place.from) * map.width - 1.5), height: map.height)
                all.addPath(Path(roundedRect: shot, cornerRadius: min(2, shot.width / 3)))
            }
            return all
        }
    }

    /// On its own, because it moves many times a second and the map doesn't.
    private struct Playhead: View {
        let model: DirectingModel
        let total: Double
        let width: CGFloat

        var body: some View {
            Rectangle().fill(Theme.white).frame(width: 2, height: CutMap.blocks + 10)
                .shadow(color: Theme.void, radius: 1.5)
                .offset(x: min(model.time / total, 1) * width - 1, y: CutMap.names - 5)
                .accessibilityElement()
                .accessibilityLabel("Position in the cut")
                .accessibilityValue(clock(model.time))
                .accessibilityAdjustableAction { model.seek(to: model.time + ($0 == .increment ? 5 : -5)) }
        }
    }
}
