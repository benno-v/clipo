import AppKit
import SwiftUI

/// What you look at in the last step: the thumbnail, or one of the places where you post.
enum PostPage: Hashable {
    case picture
    case place(Post.Channel)

    var name: String {
        switch self {
        case .picture: "Thumbnail"
        case .place(let channel): PostFolder.name(of: channel)
        }
    }
}

/// The last step, for the video on screen: everything that you need to post it, ready to copy and to drag (see `PostModel`).
struct PostDesk<Rooms: View>: View {
    private enum Side: String, CaseIterable { case notes = "Notes", way = "Your way" }

    let model: DirectingModel
    let rooms: Rooms
    @State private var page: PostPage
    @State private var side = Side.notes
    /// While you aren't typing anywhere, Command and V brings in Claude's answer.
    @FocusState private var isResting: Bool

    private var posting: PostModel { model.posting }

    init(model: DirectingModel, rooms: Rooms, page: PostPage) {
        self.model = model
        self.rooms = rooms
        _page = State(initialValue: page)
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Hairline()
            HStack(spacing: 0) {
                if let item = Item(model) { pages(item) } else { BeforeThat(model: model) }
                Hairline(isUpright: true)
                panel
            }
        }
        .background { Color.clear.focusable().focused($isResting).focusEffectDisabled().accessibilityHidden(true) }
        .onChange(of: model.work) { _, now in if now != nil { isResting = true } }
        .pasteDestination(for: String.self) { model.claude.paste($0.joined(separator: "\n")) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in posting.look() }
        .onAppear { isResting = true }
    }

    private var bar: some View {
        HStack(spacing: 14) {
            rooms
            Button { posting.leave() } label: { Label("Back to the cut", systemImage: "chevron.left") }.buttonStyle(LineButton())
            Hairline(isUpright: true).frame(height: 20)
            VideoTabs(model: model, canAdd: false)
            if let done = model.exportProgress {
                ExportProgress(model: model, done: done)
            } else if posting.inside.folder != nil {
                Button("Open the folder") { posting.openFolder() }.buttonStyle(CommandButton())
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
    }

    private func pages(_ item: Item) -> some View {
        let all = [PostPage.picture] + item.post.channels.map(PostPage.place), now = all.contains(page) ? page : .picture
        return VStack(spacing: 0) {
            Tabs(all, now: now, name: \.name) { page = $0 }
            Hairline()
            ScrollView {
                Group {
                    switch now {
                    case .picture: PicturePage(item: item)
                    case .place(.youTube): YouTubePage(item: item)
                    case .place(.substack): SubstackPage(item: item)
                    case .place(.x): XPage(item: item)
                    }
                }
                .padding(28)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .id(now)
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            let item = Item(model)
            if item != nil {
                Tabs(Side.allCases, now: side, name: \.rawValue) { side = $0 }
                Hairline()
            }
            SidePanel(model: model) {
                if let problem = posting.problem { ProblemNote(text: problem) { posting.dismissProblem() }.padding(18) }
                if let item, side == .notes { PostNotes(item: item) } else { YourWay(model: model) }
            }
        }
        .frame(width: 372)
        .background(Theme.deck)
    }
}

/// The video on screen and what goes with it, which every part of this room needs.
@MainActor
private struct Item {
    let model: DirectingModel
    let video: Video
    let post: Post

    var posting: PostModel { model.posting }

    init?(_ model: DirectingModel) {
        guard let video = model.video, let post = video.post else { return nil }
        (self.model, self.video, self.post) = (model, video, post)
    }

    func has(_ channel: Post.Channel) -> Bool { post.channels.contains(channel) }
    func hasArticle(_ channel: Post.Channel) -> Bool { post.articles.contains(channel) }
    /// The first text in here that you haven't copied yet.
    func next(of slots: [Post.Slot]) -> Post.Slot? { slots.first { post.texts[$0] != nil && !posting.copied.contains($0) } }
}

// MARK: - Before there is anything

/// What you get, and the one button for it.
private struct BeforeThat: View {
    let model: DirectingModel

    var body: some View {
        let posting = model.posting
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Get ready to post").font(.system(size: 30, weight: .semibold))
                Text("Press one button, and everything that goes with this video comes in one folder.").foregroundStyle(Theme.soft).padding(.top, 8).padding(.bottom, 26)
                Hairline()
                row("film", "The video", model.isMade ? "The one that you just made" : "The app makes it from the cut that you have now")
                ForEach(posting.channels) { channel in row("folder", PostFolder.name(of: channel), what(channel)) }
                Group {
                    if model.claudeReady {
                        VStack(alignment: .leading, spacing: 14) {
                            MakeButton(model: model, name: "Get it ready") { posting.getReady() }.disabled(model.work != nil || model.timeline == nil)
                            Text("""
                                Claude writes the texts, from what you say and show in this video. The thumbnails are drawn on this Mac, from good moments of \
                                \(model.hasFace ? "you and your screen" : "your screen"). You can change all of it afterwards, and nothing is posted for you.
                                """).small()
                        }
                    } else {
                        ConnectFirst(claude: model.claude, connect: model.goToSettings)
                    }
                }
                .padding(.top, 28)
            }
            .frame(maxWidth: 620)
            .padding(.vertical, 44)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
    }

    private func row(_ sign: String, _ name: String, _ about: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: sign).foregroundStyle(Theme.ice).frame(width: 20)
                Text(name).font(.system(size: 14, weight: .medium)).frame(width: 96, alignment: .leading)
                Text(about).words(Theme.soft)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14)
            Hairline()
        }
    }

    private func what(_ channel: Post.Channel) -> String {
        let hasArticle = model.posting.articles.contains(channel)
        return switch channel {
        case .youTube: "A thumbnail, the title, the description with the parts of your video, and the tags"
        case .substack: hasArticle ? "A thumbnail and an article" : "A thumbnail and a short post"
        case .x: "A thumbnail, the post for the video and three posts for the days after\(hasArticle ? ", and an article with its own picture" : "")"
        }
    }
}

// MARK: - The thumbnail

/// The thumbnail, and everything that you can choose about it.
private struct PicturePage: View {
    let item: Item

    private var posting: PostModel { item.posting }
    private var picture: Post.Picture { item.post.picture }

    var body: some View {
        if item.video.format == .wide {
            VStack(alignment: .leading, spacing: 26) {
                big
                choices
            }
        } else {
            HStack(alignment: .top, spacing: 28) {
                big.frame(width: 290)
                VStack(alignment: .leading, spacing: 26) { choices }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var big: some View {
        Drawing(image: posting.pictures[posting.main], shape: Thumbnail.size(posting.main, item.video.format))
            .overlay {
                if posting.isDrawing {
                    VStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        if posting.pictures.isEmpty { Text("Looking for a good moment").small() }
                    }
                    .padding(12)
                    .background(Theme.void.opacity(0.7), in: RoundedRectangle(cornerRadius: Theme.corner))
                }
            }
            .overlay { CornerMarks(length: 12).stroke(Theme.edge, lineWidth: 1.5).padding(-8) }
            .dragged(posting.inside.pictures[posting.main])
            .accessibilityLabel("Your thumbnail")
    }

    @ViewBuilder
    private var choices: some View {
        part("How it looks") {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Post.Picture.Design.allCases) { design in
                    let isOn = design == picture.design
                    Button { posting.setPicture { $0.design = design } } label: {
                        VStack(spacing: 8) {
                            Drawing(image: posting.looks[design], shape: Thumbnail.size(posting.main, item.video.format))
                                .overlay(Rectangle().strokeBorder(isOn ? Theme.ice : .clear, lineWidth: 2))
                            Text(design.name).font(.system(size: 12, weight: .medium)).foregroundStyle(isOn ? Theme.white : Theme.soft).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
        part("The words on it") {
            SavingField("Two to four big words", text: picture.words) { posting.setWords($0, of: item.video.id) }.id("words \(item.video.id)")
            let others = picture.ideas.filter { $0 != picture.words }
            if !others.isEmpty {
                WrappingRow { ForEach(others, id: \.self) { idea in Button(idea) { posting.setWords(idea, of: item.video.id) }.buttonStyle(LineButton()) } }
            }
        }
        part("Colour") {
            let usual = item.model.look.accent
            AccentDots(now: picture.accent ?? usual) { accent in posting.setPicture { $0.accent = accent == usual ? nil : accent } }
        }
        part("Another moment") {
            WrappingRow {
                if picture.face != nil { Button("Another one of you") { posting.another(.you) } }
                if picture.design == .window || picture.face == nil { Button("Another part of the screen") { posting.another(.screen) } }
            }
            .buttonStyle(LineButton())
            .disabled(posting.isDrawing)
        }
        // YouTube and X take the same shape.
        let others = [PostFolder.Role.substackPicture, .xArticlePicture].filter { $0 != posting.main && $0.isWanted(in: item.post) }
        if !others.isEmpty {
            part("In the other shapes") {
                WrappingRow(spacing: 18) {
                    ForEach(others, id: \.self) { role in
                        let shape = Thumbnail.size(role, item.video.format)
                        VStack(alignment: .leading, spacing: 7) {
                            Drawing(image: posting.pictures[role], shape: shape).frame(width: 104 * shape.width / shape.height, height: 104)
                            Text(role == .substackPicture ? "For Substack" : "On top of your article on X").small()
                        }
                        .dragged(posting.inside.pictures[role])
                    }
                }
            }
        }
    }

    private func part(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Caps(name).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// A thumbnail in the shape that it has, also before it is drawn.
private struct Drawing: View {
    let image: CGImage?
    let shape: CGSize

    var body: some View {
        Theme.raised.aspectRatio(shape, contentMode: .fit)
            .overlay { if let image { Image(decorative: image, scale: 1).resizable() } }
            .overlay(Rectangle().strokeBorder(Theme.line))
    }
}

private extension View {
    /// You can drag this out of the window, to where you need the file.
    @ViewBuilder
    func dragged(_ file: URL?) -> some View {
        if let file { onDrag { NSItemProvider(object: file as NSURL) }.help("Drag it to where you need it") } else { self }
    }
}

// MARK: - The places where you post

private struct YouTubePage: View {
    let item: Item

    var body: some View {
        let next = item.next(of: item.post.slots(.youTube))
        VStack(alignment: .leading, spacing: 30) {
            Step(1, "Open YouTube Studio. Click Create at the top right, and then Upload videos.", go: ("Open YouTube Studio", Links.Posting.youTube))
            Step(2, "Drag the video into the window that opens there.") { FileCard(item: item) }
            Step(3, "Copy the title and the description.") {
                TextCard(item: item, slot: .youTubeTitle, isNext: next == .youTubeTitle)
                TextCard(item: item, slot: .youTubeDescription, isNext: next == .youTubeDescription)
            }
            Step(4, "Under Thumbnail, upload this picture.") { FileCard(item: item, role: .youTubePicture) }
            Step(5, "Click Show more, and copy the tags.") { TextCard(item: item, slot: .youTubeTags, isNext: next == .youTubeTags) }
            if item.post.channels.count > 1 {
                Step(6, "Is it on YouTube? Paste its link here. It then goes in your other texts by itself.") { LinkField(item: item, link: .youTube) }
            }
        }
    }
}

private struct SubstackPage: View {
    let item: Item

    var body: some View {
        let next = item.next(of: item.post.slots(.substack)), text: Post.Slot = item.hasArticle(.substack) ? .substackArticle : .substackPost
        VStack(alignment: .leading, spacing: 30) {
            Step(1, "Open Substack and go to your dashboard. Click Create, and then Article.", go: ("Open Substack", Links.Posting.substack))
            Step(2, "Copy the title and the subtitle.") {
                TextCard(item: item, slot: .substackTitle, isNext: next == .substackTitle)
                TextCard(item: item, slot: .substackSubtitle, isNext: next == .substackSubtitle)
            }
            Step(3, "Copy the \(text == .substackArticle ? "article" : "post"), and paste it under them.") {
                TextCard(item: item, slot: text, isNext: next == text)
                if item.has(.youTube) {
                    Text("Is there only a link where your video should be? Cut it there, and paste it once more by itself on an empty line.").small()
                }
            }
            Step(4, "Click Settings at the bottom there. Under Social preview, upload this picture.") { FileCard(item: item, role: .substackPicture) }
            if item.has(.x) {
                Step(5, "Is it out? Paste its link here. It then goes in your texts for X by itself.") { LinkField(item: item, link: .substack) }
            }
        }
    }
}

private struct XPage: View {
    let item: Item
    /// Without Premium, X takes a video of at most this many seconds.
    private static let most = 140.0

    var body: some View {
        let next = item.next(of: item.post.slots(.x)), length = item.model.duration, hasArticle = item.hasArticle(.x)
        VStack(alignment: .leading, spacing: 30) {
            Step(1, "Start a new post on X with the video in it, and copy this text.", go: ("Open X", Links.Posting.x)) {
                FileCard(item: item)
                if length > Self.most {
                    Text("""
                        Your video is \(clock(length)), and without Premium X takes at most \(clock(Self.most)). \
                        \(item.video.format == .wide ? "A short works too: go back to the cut and press Find shorts." : "")
                        """).small(Theme.amber)
                }
                TextCard(item: item, slot: .xPost, isNext: next == .xPost)
            }
            if hasArticle {
                Step(2, "Open Articles on X and click Write. Copy the title and the article, and put the picture on top.", go: ("Open Articles", Links.Posting.xArticles)) {
                    TextCard(item: item, slot: .xArticleTitle, isNext: next == .xArticleTitle)
                    TextCard(item: item, slot: .xArticle, isNext: next == .xArticle)
                    FileCard(item: item, role: .xArticlePicture)
                }
                Step(3, "Is the article out? Paste its link here. It then goes in the posts below by itself.") { LinkField(item: item, link: .xArticle) }
            }
            Step(hasArticle ? 4 : 2, "Bring more people to it with these three. To plan one, click the calendar under your text on X.") {
                ForEach(Post.Slot.promos) { slot in TextCard(item: item, slot: slot, isNext: next == slot) }
                FileCard(item: item, role: .xPicture)
            }
        }
    }
}

// MARK: - Their pieces

/// One thing that you do there, with a button that takes you there, and what you need for it.
private struct Step<Content: View>: View {
    private let number: Int
    private let words: String
    private let go: (name: String, place: URL)?
    private let content: Content

    init(_ number: Int, _ words: String, go: (String, URL)? = nil, @ViewBuilder content: () -> Content) {
        self.number = number
        self.words = words
        self.go = go
        self.content = content()
    }

    var body: some View {
        GuideStep(number) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(words).font(.system(size: 14, weight: .medium)).words()
                    Spacer(minLength: 0)
                    if let go { Button(go.name) { NSWorkspace.shared.open(go.place) }.buttonStyle(LineButton()) }
                }
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private extension Step where Content == EmptyView {
    init(_ number: Int, _ words: String, go: (String, URL)? = nil) { self.init(number, words, go: go) { EmptyView() } }
}

/// The video or a picture from the folder, to drag to where you need it.
private struct FileCard: View {
    let item: Item
    /// nil for the video.
    var role: PostFolder.Role?

    private var file: URL? { role.map { item.posting.inside.pictures[$0] } ?? item.posting.inside.film }

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let role, let picture = item.posting.pictures[role] {
                    Image(decorative: picture, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: role == nil ? "film" : "photo").font(.system(size: 17)).foregroundStyle(Theme.soft).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.raised)
                }
            }
            .frame(width: 88, height: 50)
            VStack(alignment: .leading, spacing: 4) {
                Text(file?.lastPathComponent ?? (role == nil ? "The video" : "The picture")).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(about).small()
            }
            Spacer(minLength: 0)
            if let file { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(LineButton()) }
        }
        .padding(10)
        .background(Theme.deck)
        .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.edge, style: StrokeStyle(lineWidth: 1, dash: file == nil ? [5, 4] : [])))
        .contentShape(Rectangle())
        .dragged(file)
    }

    private var about: String {
        if file != nil { return role == .xPicture ? "Put it with a post that has no video. You can drag it from here." : "You can drag it from here" }
        if role == nil { return item.model.exportProgress == nil ? "It isn't made yet. Press Make the video on the right." : "It is being made" }
        return "It is being drawn"
    }
}

/// One text: how long it is, what it still needs, the text itself, and the button that copies it.
private struct TextCard: View {
    let item: Item
    let slot: Post.Slot
    /// The one to copy now.
    let isNext: Bool

    private var posting: PostModel { item.posting }

    var body: some View {
        let whole = item.post.whole(slot, under: posting.footer)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Text(Post.name(of: slot)).foregroundStyle(Theme.soft)
                if !whole.isEmpty { Text(length(of: whole)).small(Theme.dim) }
                Spacer(minLength: 0)
                if slot.channel == .x, slot.most != nil {
                    Button("Open in X") { posting.openInX(slot) }.buttonStyle(LineButton()).disabled(whole.isEmpty || !isComplete)
                        .help("Your browser opens a new post with this text in it. It isn't posted until you press Post there.")
                }
                NextButton(posting.copied.contains(slot) ? "Copied" : "Copy", isNext: isNext) { posting.copy(slot) }.disabled(whole.isEmpty)
            }
            if slot.hasMarkup, item.post.texts[slot] != nil {
                Article(item: item, slot: slot)
            } else {
                SavingField(posting.isWriting ? "Claude is writing this one" : "Nothing here yet", text: item.post.shown(slot), lines: lines) {
                    posting.set(slot, of: item.video.id, to: $0)
                }
                .id("\(slot.id) \(item.video.id)")
            }
            ForEach(troubles(whole), id: \.self) { Text($0).small(Theme.amber) }
            if slot == .youTubeTitle { otherTitles }
            if slot == .youTubeDescription { comesUnder }
        }
    }

    private var lines: Int {
        switch slot {
        case .youTubeDescription: 16
        case .xPost, .promo1, .promo2, .promo3: 9
        default: 4
        }
    }

    private func length(of text: String) -> String {
        if let most = slot.most { return "\(slot.length(of: text)) of \(most)" }
        let words = text.split(whereSeparator: \.isWhitespace).count
        return slot.hasMarkup ? "\(words.formatted()) words" : "\(text.count)"
    }

    /// Nothing in it still waits for you.
    private var isComplete: Bool { item.post.missingLinks(in: [slot]).isEmpty && item.post.gaps(in: slot).isEmpty }

    private func troubles(_ text: String) -> [String] {
        let links = item.post.missingLinks(in: [slot]).map { link in
            "Your \(link.name) link isn't in it yet. Post that one first, and then paste its link \(link == .xArticle ? "above" : "under \(PostFolder.name(of: link == .youTube ? .youTube : .substack))")."
        }
        return [slot.trouble(with: text)].compactMap { $0 } + links + item.post.gaps(in: slot).map { "Only you know \($0). Fill it in on the right." }
    }

    @ViewBuilder
    private var otherTitles: some View {
        let others = item.post.titles.filter { $0 != item.post.shown(slot) }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(others, id: \.self) { title in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(title).words(Theme.soft)
                        Spacer(minLength: 0)
                        Button("Use this one") { posting.pick(title: title) }.buttonStyle(.plain).foregroundStyle(Theme.ice).font(.system(size: 12))
                    }
                }
            }
            .padding(.horizontal, 11)
        }
    }

    /// What you copy along with the description.
    @ViewBuilder
    private var comesUnder: some View {
        let under = [item.post.chapters, posting.footer].filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !under.isEmpty, item.post.texts[slot] != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("This comes under it by itself:").small(Theme.dim)
                Text(under).small()
            }
            .padding(.horizontal, 11)
        }
    }
}

/// Where you paste the link of what you posted.
private struct LinkField: View {
    let item: Item
    let link: Post.Link

    var body: some View {
        SavingField("The link of your \(link == .youTube ? "video on YouTube" : (link == .substack ? "post on Substack" : "article on X"))", text: item.post.links[link] ?? "") {
            item.posting.setLink(link, of: item.video.id, to: $0)
        }
        .id("\(link.id) \(item.video.id)")
    }
}

/// An article the way it looks where you paste it. You can also change a word in it yourself.
private struct Article: View {
    let item: Item
    let slot: Post.Slot
    @State private var isWhole = false
    @State private var isChanging = false
    private static let short: CGFloat = 270

    var body: some View {
        let text = item.post.shown(slot), isLong = text.count > 1400
        VStack(alignment: .leading, spacing: 10) {
            if isChanging {
                SavingField("Nothing here yet", text: text, lines: 32) { item.posting.set(slot, of: item.video.id, to: $0) }.id("\(slot.id) \(item.video.id)")
                Text("A heading starts with ##, and words between ** are bold.").small()
            } else {
                Written(blocks: Markup.blocks(text))
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: isLong && !isWhole ? Self.short : nil, alignment: .top)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if isLong, !isWhole { LinearGradient(colors: [Theme.deck.opacity(0), Theme.deck], startPoint: .top, endPoint: .bottom).frame(height: 70) }
                    }
                    .background(Theme.deck)
                    .overlay(RoundedRectangle(cornerRadius: Theme.corner).strokeBorder(Theme.edge))
            }
            HStack(spacing: 8) {
                if isLong, !isChanging { Button(isWhole ? "Show less" : "Read all of it") { isWhole.toggle() } }
                Button(isChanging ? "Done" : "Change a word") { isChanging.toggle() }
            }
            .buttonStyle(LineButton())
        }
    }
}

/// Headings, lists and links, drawn.
private struct Written: View {
    let blocks: [Markup.Block]

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block.kind {
                case .heading(let level):
                    Text(Self.words(block.items[0])).font(.system(size: level == 1 ? 20 : (level == 2 ? 17 : 15), weight: .semibold)).padding(.top, 8).accessibilityAddTraits(.isHeader)
                case .words: Text(Self.words(block.items[0]))
                case .bullets: points(block.items) { _ in "•" }
                case .steps(let first): points(block.items) { "\(first + $0)." }
                case .quote:
                    Text(Self.words(block.items[0])).italic().padding(.leading, 14).overlay(alignment: .leading) { Rectangle().fill(Theme.edge).frame(width: 2) }
                case .code:
                    Text(verbatim: block.items[0].map(\.text).joined()).font(.system(size: 12, design: .monospaced))
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.corner))
                }
            }
        }
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }

    private func points(_ items: [[Markup.Run]], _ mark: @escaping (Int) -> String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text(mark(index)).foregroundStyle(Theme.soft).frame(minWidth: 16, alignment: .trailing)
                    Text(Self.words(item))
                }
            }
        }
    }

    private static func words(_ runs: [Markup.Run]) -> AttributedString {
        runs.reduce(into: AttributedString()) { all, run in
            var part = AttributedString(run.text), look: InlinePresentationIntent = []
            if run.isBold { look.insert(.stronglyEmphasized) }
            if run.isItalic { look.insert(.emphasized) }
            if run.isCode { look.insert(.code) }
            if !look.isEmpty { part.inlinePresentationIntent = look }
            if run.link != nil { part.foregroundColor = Theme.ice }
            if run.isGap { part.foregroundColor = Theme.amber }
            all += part
        }
    }
}

// MARK: - On the right

/// What is in the folder, what Claude says about it, and what you think.
private struct PostNotes: View {
    let item: Item
    private let quick = ["Shorter", "More the way I talk", "Less like an advert", "Other words on the thumbnail"]

    private var model: DirectingModel { item.model }
    private var posting: PostModel { item.posting }
    private var post: Post { item.post }

    var body: some View {
        folder
        if !model.claudeReady {
            ConnectFirst(claude: model.claude, connect: model.goToSettings).padding(18)
            Hairline()
        }
        if !posting.isWriting { claude }
        notes
        if model.claudeReady { YourClaude(way: model.claude.way, settings: model.goToSettings) }
    }

    private var folder: some View {
        Block("In your folder") {
            SavingField("What is this video about?", text: post.topic) { posting.setTopic($0, of: item.video.id) }.id(item.video.id)
                .help("The folder is called after it")
            film
            texts
            line("Thumbnails", isThere: PostFolder.Role.pictures.allSatisfy { !$0.isWanted(in: post) || posting.inside.pictures[$0] != nil }) {
                Text(posting.isDrawing ? "Being drawn" : (posting.inside.pictures.isEmpty ? "Not there yet" : "Ready")).small()
            }
            if posting.isFolderGone {
                Text("The folder isn't where the app put it. Did you move it, or give it another name in Finder?").small(Theme.amber)
                Button("Make it again") { posting.makeFolderAgain() }.buttonStyle(LineButton())
            }
        }
    }

    private var film: some View {
        line("Video", isThere: posting.hasNewestFilm) {
            if let done = model.exportProgress {
                Text("\(Int(done * 100))%").font(Theme.digits(14)).foregroundStyle(Theme.soft)
            } else if model.isMade {
                Text(posting.hasNewestFilm ? "Ready" : "Not there yet").small()
            } else {
                MakeButton(model: model, name: posting.inside.film == nil ? "Make the video" : "Make the newest one", isNext: false) { model.export() }
                    .disabled(model.timeline == nil)
            }
        }
    }

    @ViewBuilder
    private var texts: some View {
        line("Texts", isThere: post.missing.isEmpty && !posting.isAboutOlderCut) {
            if posting.isWriting {
                Text("Claude is writing").small()
            } else if post.missing.isEmpty {
                Text("Ready").small()
            } else {
                Button(post.hasTexts ? "Write what is missing" : "Let Claude write them") { posting.writeMissing() }.buttonStyle(LineButton()).disabled(!canAsk)
            }
        }
        if posting.isAboutOlderCut, !posting.isWriting {
            Text("You have another cut now. Do the texts still fit?").small(Theme.amber)
            Button("Write them again") { posting.writeEverything() }.buttonStyle(LineButton()).disabled(!canAsk)
        }
    }

    private func line(_ name: String, isThere: Bool, @ViewBuilder _ end: () -> some View) -> some View {
        HStack(spacing: 10) {
            StatusLight(name: name, state: isThere ? .ready : .attention)
            Spacer(minLength: 0)
            end()
        }
        .frame(minHeight: 28)
    }

    private var canAsk: Bool { model.claudeReady && model.work == nil }

    /// What Claude says about the texts, and what only you can fill in.
    @ViewBuilder
    private var claude: some View {
        let gaps = post.slots.flatMap(post.gaps).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !post.said.isEmpty || !post.ask.isEmpty || !gaps.isEmpty {
            Block("From Claude") {
                if !post.said.isEmpty { Text(post.said).font(.system(size: 14)).lineSpacing(3).words().textSelection(.enabled) }
                if !post.ask.isEmpty { Text(post.ask).words(Theme.ice).textSelection(.enabled) }
                ForEach(gaps, id: \.self) { gap in GapField(gap: gap) { posting.fill(gap, with: $0) } }
            }
        }
    }

    private var notes: some View {
        @Bindable var posting = posting
        let hasNote = !posting.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Block("What do you think?") {
            TextField("Say it like you'd say it to a person. The title is dull, and I never say “exciting”.", text: $posting.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...8)
                .padding(11)
                .field()
            WrappingRow {
                ForEach(quick, id: \.self) { text in Button(text) { posting.add(note: text) }.buttonStyle(LineButton()) }
            }
            HStack(spacing: 12) {
                Button("Change the texts") { posting.sendNotes() }
                    .buttonStyle(CommandButton())
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canAsk || !hasNote || !post.hasTexts)
                Text(model.claudeReady ? "or Command and Return" : "Connect Claude first").small()
            }
            .padding(.top, 2)
            if posting.canGoBack { Button("Put the texts from before back") { posting.goBack() }.buttonStyle(LineButton()).disabled(model.work != nil) }
        }
    }
}

/// Something in the texts that only you know.
private struct GapField: View {
    let gap: String
    let fill: (String) -> Void
    @State private var words = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Only you know: \(String(gap.dropFirst().dropLast()))").small(Theme.amber)
            HStack(spacing: 8) {
                TextField("Type it here", text: $words).textFieldStyle(.plain).padding(.horizontal, 11).frame(height: 28).field().onSubmit { fill(words) }
                Button("Fill it in") { fill(words) }.buttonStyle(LineButton()).disabled(words.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}

/// Where you post and how you write. You say it once, and it counts for every video after that.
private struct YourWay: View {
    let model: DirectingModel

    private var posting: PostModel { model.posting }

    var body: some View {
        Block("Where you post") {
            ForEach(Post.Channel.allCases) { channel in
                let isOn = posting.channels.contains(channel)
                Toggle(channel.name, isOn: Binding(get: { isOn }, set: { posting.setChannel(channel, $0) })).toggleStyle(LineSwitch())
                    .disabled(isOn && posting.channels.count == 1)
                if isOn, channel.takesArticles {
                    Toggle("With an article", isOn: Binding(get: { posting.articles.contains(channel) }, set: { posting.setArticle(channel, $0) })).toggleStyle(LineSwitch())
                        .foregroundStyle(Theme.soft).padding(.leading, 16)
                }
            }
            if let post = posting.post, post.hasTexts, !post.missing.isEmpty, !posting.isWriting {
                Button("Let Claude write what is missing") { posting.writeMissing() }.buttonStyle(CommandButton()).disabled(!model.claudeReady || model.work != nil)
            }
        }
        Block("How you write") {
            SavingField("Your own rules, or a piece that you wrote yourself", text: posting.voice, lines: 12) { posting.setVoice($0) }
            Text("It goes to Claude with every question about your texts, so that they sound like you. Without it, Claude goes by how you talk in the video.").small()
        }
        Block("Under every description on YouTube") {
            SavingField("Your links, for instance", text: posting.footer, lines: 8) { posting.setFooter($0) }
            Text("Claude never gets this.").small()
        }
        if !posting.wishes.isEmpty {
            Block("Your wishes, so far") { TasteList(rules: posting.wishes, forget: posting.forget) }
        }
    }
}
