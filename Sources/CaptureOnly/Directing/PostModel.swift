import AppKit
import Observation

/// The last step: everything that you need to post the video that is open in the Directing room. One button makes the
/// video, asks your Claude for the texts, draws the thumbnails and puts all of it in one folder (see `PostFolder`). From
/// then on that folder follows what you change here. Posting is up to you, because the app can't reach the internet.
@MainActor
@Observable
final class PostModel {
    /// What a thumbnail can show.
    enum Subject { case you, screen }

    /// One video of one recording. You can have gone on to another one while its folder is still in the works.
    private struct Place: Equatable {
        var project: Project
        var recording: DirectableRecording
        var video: Int
    }

    /// What is in the folder of this video right now.
    struct Inside: Equatable {
        /// nil when there is no folder (any more).
        var folder: URL?
        var film: URL?
        var pictures: [PostFolder.Role: URL] = [:]
    }

    /// The thumbnails as you see them in the window. Nothing in here changes after it is made.
    private struct Small: @unchecked Sendable {
        var pictures: [PostFolder.Role: CGImage] = [:]
        var looks: [Post.Picture.Design: CGImage] = [:]
    }

    /// You are here now, and not at the cut.
    private(set) var isOpen = false
    /// How you write, in your own words. It goes to Claude with every question about your texts.
    private(set) var voice: String
    /// Your own lines under every description on YouTube. Claude never gets them.
    private(set) var footer: String
    private var taste: Taste
    /// What you think of the texts.
    var draft = ""
    /// A problem to show, in plain words.
    private(set) var problem: String?

    private(set) var inside = Inside()
    private(set) var pictures: [PostFolder.Role: CGImage] = [:]
    private(set) var looks: [Post.Picture.Design: CGImage] = [:]
    /// True while it looks for a good moment, or draws one.
    private(set) var isDrawing = false
    /// The texts that you copied since they last changed.
    private(set) var copied: Set<Post.Slot> = []
    /// The texts from before Claude changed them.
    private var earlier: Post?
    /// Where you posted the last time. The next video starts with that.
    private var usual: (channels: [Post.Channel], articles: [Post.Channel])
    /// The folders that have to be brought up to date. The first one is being done now.
    private var toSave: [Place] = []

    /// The room owns this, so it is only gone when this is too.
    @ObservationIgnored private weak var room: DirectingModel?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let bin: Bin
    /// Where a text goes that you copy. Tests bring their own.
    @ObservationIgnored var clipboard = NSPasteboard.general
    /// The video that all of the above is about.
    @ObservationIgnored private var shown: Int?
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    /// Looking through a recording and cutting you out take a while, so both happen once.
    @ObservationIgnored private var found: [(place: Place, subject: Subject, moments: Task<[Double], Never>)] = []
    @ObservationIgnored private var cutOuts: [(recording: URL, t: Double, face: Task<Thumbnail.Face?, Never>)] = []

    private static let voiceKey = "posts.voice", footerKey = "posts.footer", placesKey = "posts.places", article = ".article"

    init(room: DirectingModel, defaults: UserDefaults, bin: Bin) {
        self.room = room
        self.defaults = defaults
        self.bin = bin
        taste = Taste("posts.taste", in: defaults)
        voice = CutCheck.text(defaults.string(forKey: Self.voiceKey) ?? "", limit: PostPrompt.longestVoice)
        footer = CutCheck.text(defaults.string(forKey: Self.footerKey) ?? "", limit: 2000)
        let saved = defaults.stringArray(forKey: Self.placesKey) ?? Post.Channel.allCases.map(\.rawValue)
        let post = Post(channels: Post.Channel.allCases.filter { saved.contains($0.rawValue) },
                        articles: Post.Channel.allCases.filter { saved.contains($0.rawValue + Self.article) }).checked
        usual = (post.channels, post.articles)
    }

    // MARK: - What there is

    /// What goes with the video on screen. nil until you ask for it.
    var post: Post? { room?.video?.post }
    /// What you told Claude about your texts before.
    var wishes: [String] { taste.rules }
    var isWriting: Bool { room?.work == .writing }
    var canGoBack: Bool { earlier != nil }
    /// The project in which a folder is being brought up to date.
    var whereBusy: Project? { toSave.first?.project }

    private var place: Place? {
        guard let room, let project = room.project, let recording = room.recording, let video = room.video else { return nil }
        return Place(project: project, recording: recording, video: video.id)
    }

    /// You gave the folder another name in Finder, moved it or threw it away. It isn't made again until you say so.
    var isFolderGone: Bool { post?.folder.isEmpty == false && inside.folder == nil }
    /// The video in the folder is the one that you see now.
    var hasNewestFilm: Bool { inside.film != nil && room?.isMade == true && post?.written[PostFolder.video]?.fingerprint == room?.video?.made?.fingerprint }
    /// The thumbnail that you see big: the one for the first place where you post.
    var main: PostFolder.Role { post.map(PostFolder.Role.main) ?? .youTubePicture }
    /// The cut has become another one since the texts were written.
    var isAboutOlderCut: Bool { post?.hasTexts == true && post?.cut != room?.cut?.id }

    func dismissProblem() { problem = nil }

    // MARK: - Coming and going

    func open() {
        guard let room, room.video != nil else { return }
        room.pause()
        isOpen = true
        show()
    }

    func leave() { isOpen = false }

    /// Another video is on screen, or you came back to this one.
    func show() {
        guard isOpen, let place else { return }
        if shown != place.video { forget() }
        shown = place.video
        look()
        draw()
        save(place)
    }

    /// Looks at what is in the folder. You may have changed something in Finder.
    func look() {
        guard let place, let post else { return inside = Inside() }
        var now = Inside(folder: PostFolder.place(of: post, in: place.project), film: PostFolder.film(of: post, in: place.project))
        for role in PostFolder.Role.pictures { now.pictures[role] = PostFolder.file(role, of: post, in: place.project) }
        if now != inside { inside = now }
    }

    /// Another recording is next. A folder that is in the works is finished all the same.
    func close() {
        isOpen = false
        forget()
        (found, cutOuts) = ([], [])
    }

    private func forget() {
        drawing?.cancel()
        (inside, pictures, looks, isDrawing) = (Inside(), [:], [:], false)
        (copied, earlier, draft, problem, shown) = ([], nil, "", nil, nil)
    }

    // MARK: - Where you post it

    /// For this video, or for the next one as long as it has nothing yet.
    var channels: [Post.Channel] { post?.channels ?? usual.channels }
    var articles: [Post.Channel] { post?.articles ?? usual.articles }

    /// One place always stays on.
    func setChannel(_ channel: Post.Channel, _ isOn: Bool) { go(to: Post.Channel.allCases.filter { $0 == channel ? isOn : channels.contains($0) }, articles) }
    func setArticle(_ channel: Post.Channel, _ isOn: Bool) { go(to: channels, Post.Channel.allCases.filter { $0 == channel ? isOn : articles.contains($0) }) }

    private func go(to channels: [Post.Channel], _ articles: [Post.Channel]) {
        guard !channels.isEmpty else { return }
        let articles = articles.filter(channels.contains)
        usual = (channels, articles)
        defaults.set(channels.map(\.rawValue) + articles.map { $0.rawValue + Self.article }, forKey: Self.placesKey)
        change { ($0.channels, $0.articles) = (channels, articles) }
    }

    func setVoice(_ text: String) {
        voice = CutCheck.text(text, limit: PostPrompt.longestVoice)
        defaults.set(voice, forKey: Self.voiceKey)
    }

    func setFooter(_ text: String) {
        footer = CutCheck.text(text, limit: 2000)
        defaults.set(footer, forKey: Self.footerKey)
        copied.remove(.youTubeDescription)
        if let place { save(place) }
    }

    // MARK: - Asking Claude

    /// The one button. What can go on at the same time does.
    func getReady() {
        guard let room, let place, let video = room.video, video.post == nil, room.claudeReady, room.work == nil else { return }
        room.keep(video.id, of: place.recording) { $0.post = Post(channels: usual.channels, articles: usual.articles, chapters: video.made?.chapters ?? "") }
        write(.everything)
        if !room.isMade { room.export() }
        show()
    }

    func writeEverything() { write(.everything) }

    /// The texts that you didn't want before, or that Claude left out.
    func writeMissing() {
        guard let post, !post.missing.isEmpty else { return }
        write(post.hasTexts ? .only(post.missing) : .everything)
    }

    /// One of the notes that you can press instead of typing it.
    func add(note: String) { draft += (draft.isEmpty ? "" : "\n") + note }

    func sendNotes() {
        let notes = draft.split(separator: "\n").map { CutCheck.plain(String($0), limit: 600) }.filter { !$0.isEmpty }
        if !notes.isEmpty { write(.notes(Array(notes.prefix(DirectingModel.maxNotes)))) }
    }

    /// Like every question, it only goes to your Claude when you press a button for it.
    private func write(_ job: PostPrompt.Job) {
        guard let room, let place, let file = room.file, let video = room.video, let cut = video.cut, let post = video.post else { return }
        problem = nil
        room.ask(PostPrompt.text(job: job, post: post, cut: cut, lines: file.lines, clips: file.clips.filter(room.isThere), format: video.format,
                                 hasFace: room.hasFace, voice: voice, wishes: wishes), for: .writing) { [weak self] reply in
            self?.take(reply, for: job, at: place, cut: cut.id)
        }
    }

    private func take(_ reply: CutReply, for job: PostPrompt.Job, at place: Place, cut: Int) {
        guard let old = room?.saved(place.video, of: place.recording)?.video.post else { return }
        var new = old
        let wanted: [Post.Slot]? = if case .only(let slots) = job { slots } else { nil }
        guard let written = reply.post, new.take(written, only: wanted) else { return problem = ClaudeConnector.Problem.noAnswer.localizedDescription }
        if job == .everything {
            new.cut = cut
            // You thought of something better while Claude was writing.
            let words = old.picture.words
            if !words.isEmpty, !old.picture.ideas.contains(words) { new.picture.words = words }
        }
        (new.said, new.ask) = (CutCheck.plain(reply.said, limit: 600), CutCheck.plain(reply.ask, limit: 300))
        change(place.video) { $0 = new }
        taste.learn(reply.rule)
        guard place == self.place else { return }
        earlier = old.hasTexts ? old : nil
        copied = copied.filter { old.texts[$0] == new.texts[$0] }
        if case .notes = job { draft = "" }
    }

    func forget(_ wish: String) { taste.forget(wish) }

    /// Puts the texts back from before Claude changed them. Once more, and you have the new ones again.
    func goBack() {
        guard let old = earlier, let now = post else { return }
        earlier = now
        copied = []
        change { post in
            (post.texts, post.titles, post.cut, post.said, post.ask) = (old.texts, old.titles, old.cut, old.said, old.ask)
            (post.picture.words, post.picture.ideas) = (old.picture.words, old.picture.ideas)
        }
    }

    // MARK: - Your own changes

    /// The thumbnails and the folder follow by themselves.
    private func change(_ id: Int? = nil, _ body: (inout Post) -> Void) {
        guard let room, var place else { return }
        place.video = id ?? place.video
        guard let old = room.saved(place.video, of: place.recording)?.video.post else { return }
        var new = old
        body(&new)
        guard new != old else { return }
        room.keep(place.video, of: place.recording) { $0.post = new }
        if new.picture != old.picture || new.channels != old.channels || new.articles != old.articles { draw() }
        save(place)
    }

    /// These name their video, because you can still be typing when another one comes on screen.
    func set(_ slot: Post.Slot, of video: Int, to text: String) {
        copied.remove(slot)
        change(video) { $0.set(slot, to: text) }
    }

    func setTopic(_ text: String, of video: Int) { change(video) { $0.topic = Project.clean(text) } }
    func setWords(_ text: String, of video: Int) { change(video) { $0.picture.words = CutCheck.plain(text, limit: 60) } }

    /// A link goes in all your texts at once.
    func setLink(_ link: Post.Link, of video: Int, to text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines), good = Post.link(text)
        guard good != nil || text.isEmpty else { return problem = "That isn't a link. Copy the address of what you posted, and paste all of it." }
        problem = nil
        copied = copied.filter { post?.texts[$0]?.contains(link.gap) != true }
        change(video) { $0.links[link] = good }
    }

    func pick(title: String) {
        copied.remove(.youTubeTitle)
        change { $0.pick(title: title) }
    }

    func fill(_ gap: String, with words: String) {
        copied = copied.filter { post?.gaps(in: $0).contains(gap) != true }
        change { $0.fill(gap, with: words) }
    }

    func setPicture(_ body: (inout Post.Picture) -> Void) { change { body(&$0.picture) } }

    // MARK: - The thumbnails

    /// Goes on to the next good moment, and from the last one back to the best.
    func another(_ subject: Subject) {
        guard let place else { return }
        isDrawing = true
        Task { [weak self] in
            guard let moments = await self?.moments(subject, place), let self, self.place == place else { return }
            guard moments.count > 1 else {
                isDrawing = false
                return problem = "There is no other good moment in this recording."
            }
            change { post in
                let now = subject == .you ? post.picture.face : post.picture.screen
                let next = moments[((moments.firstIndex { $0 == now } ?? -1) + 1) % moments.count]
                if subject == .you { post.picture.face = next } else { post.picture.screen = next }
            }
        }
    }

    /// Draws what you see in the window. The first time it also looks for good moments.
    private func draw() {
        drawing?.cancel()
        guard isOpen, let place, post != nil else { return }
        isDrawing = true
        drawing = Task { [weak self] in
            await self?.findMoments(place)
            await self?.drawSmall(place)
            if !Task.isCancelled { self?.isDrawing = false }
        }
    }

    /// Picks the best moments of you and of your screen, as long as there are none.
    private func findMoments(_ place: Place) async {
        guard let picture = room?.saved(place.video, of: place.recording)?.video.post?.picture,
              picture.screen == nil || picture.face == nil && place.recording.webcam != nil else { return }
        let face = await moments(.you, place).first, screen = await moments(.screen, place).first
        room?.keep(place.video, of: place.recording) { video in
            if video.post?.picture.face == nil { video.post?.picture.face = face }
            if video.post?.picture.screen == nil { video.post?.picture.screen = screen }
        }
    }

    private func moments(_ subject: Subject, _ place: Place) async -> [Double] {
        if let known = found.first(where: { $0.subject == subject && $0.place.recording == place.recording && (subject == .you || $0.place == place) }) {
            return await known.moments.value
        }
        guard let (file, video) = room?.saved(place.video, of: place.recording) else { return [] }
        // What you left out of this video can't be on its thumbnail either.
        let recording = place.recording, used = Set(video.cut?.shots.map(\.line) ?? []), lines = file.lines.filter { used.contains($0.id) }, known = mouse(of: recording)
        let moments = Task.detached(priority: .userInitiated) {
            subject == .you ? await GoodFrames.faces(in: recording)
                : await GoodFrames.screens(in: recording, lines: lines, mouse: known ?? MouseTrack.load(for: recording))
        }
        found.append((place, subject, moments))
        return await moments.value
    }

    /// Only known while its recording is open.
    private func mouse(of recording: DirectableRecording) -> MouseTrack? { room?.recording == recording ? room?.mouse : nil }

    private func parts(_ picture: Post.Picture, _ recording: DirectableRecording) async -> Thumbnail.Parts {
        var parts = Thumbnail.Parts()
        if let t = picture.face {
            if let known = cutOuts.first(where: { $0.recording == recording.screen && $0.t == t }) {
                parts.face = await known.face.value
            } else {
                let face = Task.detached(priority: .userInitiated) { await GoodFrames.you(at: t, in: recording) }
                cutOuts = Array((cutOuts + [(recording.screen, t, face)]).suffix(2))
                parts.face = await face.value
            }
        }
        if let t = picture.screen {
            let known = mouse(of: recording)
            parts.screen = await Task.detached(priority: .userInitiated) {
                Thumbnail.Parts(screen: await GoodFrames.screen(at: t, in: recording, mouse: known ?? MouseTrack.load(for: recording)))
            }.value.screen
        }
        return parts
    }

    private func drawSmall(_ place: Place) async {
        guard !Task.isCancelled, let (file, video) = room?.saved(place.video, of: place.recording), let post = video.post else { return }
        let parts = await parts(post.picture, place.recording)
        guard !Task.isCancelled else { return }
        let small = await Task.detached(priority: .userInitiated) {
            func draw(_ picture: Post.Picture, _ role: PostFolder.Role, longest: Double) -> CGImage? {
                let size = Thumbnail.size(role, video.format), scale = longest / max(size.width, size.height)
                return Thumbnail.draw(picture, parts, look: file.look, size: CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded()))
            }
            var small = Small()
            let main = PostFolder.Role.main(of: post)
            for role in PostFolder.Role.pictures where role.isWanted(in: post) { small.pictures[role] = draw(post.picture, role, longest: 1440) }
            for design in Post.Picture.Design.allCases {
                var other = post.picture
                other.design = design
                small.looks[design] = draw(other, main, longest: 440)
            }
            return small
        }.value
        guard !Task.isCancelled, place == self.place else { return }
        (pictures, looks) = (small.pictures, small.looks)
    }

    // MARK: - The folder

    /// The finished video is there, so it goes in the folder too.
    func add(video id: Int) {
        guard let room, var place else { return }
        place.video = id
        guard let video = room.saved(id, of: place.recording)?.video, video.post != nil else { return }
        room.keep(id, of: place.recording) { $0.post?.chapters = video.made?.chapters ?? "" }
        save(place)
    }

    func makeFolderAgain() {
        if let place { save(place, again: true) }
    }

    /// Waits until every folder is up to date.
    func settle() async { await saving?.value }

    private func save(_ place: Place, again: Bool = false) {
        guard let post = room?.saved(place.video, of: place.recording)?.video.post else { return }
        guard again || post.folder.isEmpty || PostFolder.place(of: post, in: place.project) != nil else { return }
        // When something changes while its folder is being done, it is done once more.
        if !toSave.dropFirst(saving == nil ? 0 : 1).contains(place) { toSave.append(place) }
        guard saving == nil else { return }
        saving = Task { [weak self] in
            while let next = self?.toSave.first {
                await self?.bringUpToDate(next)
                self?.toSave.removeFirst()
            }
            self?.saving = nil
        }
    }

    private func bringUpToDate(_ place: Place) async {
        // You may still be busy. What you change in one go is saved in one go.
        try? await Task.sleep(for: .milliseconds(600))
        await findMoments(place)
        guard let (file, video) = room?.saved(place.video, of: place.recording), let post = video.post else { return }
        let project = place.project, film = project.finished(video).flatMap { finished in video.made.map { (file: finished, fingerprint: $0.fingerprint) } }
        let seen = Thumbnail.fingerprint(of: post.picture, look: file.look, format: video.format)
        var toDraw = PostFolder.Role.pictures.filter { $0.isWanted(in: post) }
        if post.drawn == seen { toDraw.removeAll { PostFolder.file($0, of: post, in: project) != nil } }
        let parts = toDraw.isEmpty ? Thumbnail.Parts() : await parts(post.picture, place.recording)
        let roles = toDraw, usual = project.title(of: video), footer = self.footer, bin = self.bin
        let done = await Task.detached(priority: .userInitiated) { () -> (post: Post, problem: String?) in
            var post = post
            var pictures: [PostFolder.Role: Data] = [:]
            for role in roles {
                pictures[role] = autoreleasepool {
                    Thumbnail.draw(post.picture, parts, look: file.look, size: Thumbnail.size(role, video.format)).flatMap { Thumbnail.jpeg($0) }
                }
            }
            do {
                try PostFolder.update(&post, usual: usual, video: film, pictures: pictures, under: footer, in: project, bin: bin)
                if !roles.isEmpty { post.drawn = seen }
                return (post, nil)
            } catch {
                return (post, error.localizedDescription)
            }
        }.value
        room?.keep(place.video, of: place.recording) { video in
            video.post?.folder = done.post.folder
            video.post?.written = done.post.written
            video.post?.drawn = done.post.drawn
        }
        guard place == self.place else { return }
        look()
        if let problem = done.problem { self.problem = "The folder isn't complete: \(problem)" }
    }

    // MARK: - Taking it with you

    /// Puts a text on the clipboard. An article keeps its headings, lists and links.
    func copy(_ slot: Post.Slot) {
        guard let post else { return }
        let text = post.whole(slot, under: footer)
        clipboard.clearContents()
        if slot.hasMarkup {
            let blocks = Markup.blocks(text)
            clipboard.setString(Markup.html(blocks), forType: .html)
            clipboard.setString(Markup.plain(blocks), forType: .string)
        } else {
            clipboard.setString(text, forType: .string)
        }
        copied.insert(slot)
    }

    func openFolder() {
        look()
        if let folder = inside.folder { NSWorkspace.shared.open(folder) }
    }

    /// Opens a new post on X with this text in it. Your browser gets the text, and nothing is posted until you press Post there.
    func openInX(_ slot: Post.Slot) {
        if let post, slot.channel == .x, !slot.hasMarkup { NSWorkspace.shared.open(Links.Posting.xPost(post.whole(slot))) }
    }
}
