@preconcurrency import AVFoundation
import AppKit
import Observation

/// Holds what the Directing room shows. You give notes, Claude makes the next cut, and every cut
/// is kept. Nothing here changes the recording's own files, or the originals of your clips.
@MainActor
@Observable
final class DirectingModel {
    enum Stage: Equatable {
        case library
        case reading(Double)
        case ready
        /// Why, and the problem behind it when it is about turning your voice into text.
        case failed(String, Transcriber.Problem? = nil)
    }

    enum Work: Equatable {
        case cutting, pitching, findingShorts
        /// The texts that go with a finished video, see `PostModel`.
        case writing
    }

    /// One side of a moment.
    enum Side { case start, end }

    /// Writes down what is said in a sound file, and says how far it is.
    typealias Hearing = @Sendable (URL, @escaping @Sendable (Double) -> Void) async throws -> [SpokenWord]

    private(set) var stage: Stage = .library
    /// The project you are in. Its recordings are the ones you can direct.
    private(set) var project: Project?
    private(set) var recordings: [DirectableRecording] = []
    private(set) var recording: DirectableRecording?
    private(set) var file: DirectingFile?
    /// True while a recording is opened for the first time.
    private(set) var isNew = false
    /// What you want to make of a new recording. nil until you say so.
    private(set) var wanted: VideoFormat?

    /// What Claude is busy with, or nil.
    private(set) var work: Work?
    /// The way to your own Claude.
    let claude: ClaudeLink
    /// A problem to show, in plain words.
    private(set) var problem: String?

    /// The note being typed, and the ones already lined up for the next cut.
    var draft = ""
    private(set) var notes: [String] = []
    /// Your taste, learned from your notes. Used for every recording.
    private var taste: Taste
    var rules: [String] { taste.rules }
    /// The last step: everything that you need to post the video that is open.
    @ObservationIgnored private(set) lazy var posting = PostModel(room: self, defaults: defaults, bin: bin)

    /// Goes to Settings, where you connect your Claude.
    @ObservationIgnored var goToSettings: () -> Void = {}
    @ObservationIgnored let player = AVPlayer()
    private(set) var timeline: CutTimeline?
    private(set) var time = 0.0
    /// The place in the timeline of the shot under the player. It changes far less often than `time`.
    private(set) var here: Int?
    private(set) var isPlaying = false
    /// The line whose b-roll idea is being tried out.
    private(set) var peek: String?

    /// Your files that are being copied in right now.
    private(set) var adding = 0
    /// 0 to 1 while a video is being made.
    private(set) var exportProgress: Double?
    private(set) var exported: URL?
    /// False when the drive it is on may show it to others too.
    private(set) var isExportPrivate = true
    private(set) var canUndo = false
    private(set) var canRedo = false

    @ObservationIgnored private let hear: Hearing
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let bin: Bin
    @ObservationIgnored private(set) var mouse = MouseTrack.empty
    @ObservationIgnored private var heard: [TakeLine]?
    @ObservationIgnored private var past: [DirectingFile] = []
    @ObservationIgnored private var future: [DirectingFile] = []
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var exporting: Task<Void, Never>?
    @ObservationIgnored private var timeWatcher: Any?
    /// Playing stops here, when only one shot is being watched.
    @ObservationIgnored private var stopAt: Double?
    /// What is loaded in the player. When only its look or a volume changes, it keeps playing.
    @ObservationIgnored private var loaded: Loaded?

    private struct Loaded: Equatable {
        var recording: URL
        var format: VideoFormat
        var shots: [RenderShot]
        var song: URL?
        var sounds: [Double]
    }

    private static let lookKey = "directing.look"
    static let maxNotes = 20
    private static let maxUndo = 60

    init(claude: ClaudeLink = ClaudeLink(), defaults: UserDefaults = .standard, project: Project? = nil, bin: Bin = .mac,
         hear: @escaping Hearing = { try await Transcriber.words(in: $0, progress: $1) }) {
        self.claude = claude
        self.bin = bin
        self.hear = hear
        self.defaults = defaults
        self.project = project
        taste = Taste("directing.taste", in: defaults)
        player.actionAtItemEnd = .pause
        timeWatcher = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now.seconds) }
        }
    }

    // MARK: - What the room shows

    var lines: [TakeLine] { file?.lines ?? [] }
    var clips: [Clip] { file?.clips ?? [] }
    var videos: [Video] { file?.videos ?? [] }
    var video: Video? { file.flatMap { $0.videos.indices.contains($0.open) ? $0.videos[$0.open] : nil } }
    var cuts: [Cut] { video?.cuts ?? [] }
    var cut: Cut? { video?.cut }
    var look: Look { file?.look ?? Look() }
    var hasFace: Bool { recording?.webcam != nil }
    var duration: Double { timeline?.duration ?? 0 }
    var currentShot: RenderShot? { here.flatMap { index in timeline.flatMap { $0.shots.indices.contains(index) ? $0.shots[index] : nil } } }
    var claudeReady: Bool { claude.isReady }
    var isBusy: Bool { work != nil || exportProgress != nil }
    var hasNotes: Bool { !notes.isEmpty || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// Claude hasn't made a cut of this video yet.
    var needsFirstCut: Bool { cuts.allSatisfy { $0.isRough || $0.byHand } }

    /// Lines that aren't in this cut.
    var leftOut: [TakeLine] {
        guard let cut else { return [] }
        let used = Set(cut.shots.map(\.line))
        return lines.filter { !used.contains($0.id) }
    }

    /// Approved shots that you still have to film.
    var toFilm: [Broll] { cut?.usableBroll.filter { $0.use && $0.kind == .film && $0.clip.isEmpty } ?? [] }

    /// The moment under the player: its place in the cut, and its line without anything taken off.
    var moment: (index: Int, shot: Shot, line: TakeLine)? {
        guard let id = currentShot?.line.id, let index = cut?.shots.firstIndex(where: { $0.line == id }), let shot = cut?.shots[index],
              let line = file?.material.first(where: { $0.id == id }) else { return nil }
        return (index, shot, line)
    }

    /// False when the copy of a clip is no longer in the project.
    func isThere(_ clip: Clip) -> Bool { project.flatMap { OwnFiles.find(clip.file, .clip, in: $0) } != nil }

    /// Your own songs in this project.
    private(set) var ownMusic: [String] = []
    /// Your songs in other projects. Choosing one copies it into this project.
    private(set) var otherMusic: [URL] = []

    private func lookForMusic() {
        guard let project else { return }
        ownMusic = OwnFiles.all(.music, in: project)
        var names = Set(ownMusic)
        otherMusic = project.isEarlier ? [] : Project.all(in: project.folder.deletingLastPathComponent()).flatMap { other in
            OwnFiles.all(.music, in: other).filter { names.insert($0).inserted }.compactMap { OwnFiles.find($0, .music, in: other) }
        }
    }

    func dismissProblem() { problem = nil }

    // MARK: - Opening a recording

    func refresh() {
        recordings = project?.recordings ?? []
        claude.look()
    }

    /// Goes to another project. The recording that was open is closed. Its cuts are saved already.
    func use(_ project: Project?) {
        guard project != self.project else { return }
        self.project = project
        close()
    }

    func open(_ item: DirectableRecording) {
        close()
        recording = item
        stage = .reading(0)
        opening = Task { [weak self] in await self?.load(item) }
    }

    /// Opens a recording by its screen video, such as the one that was just made.
    func open(screen: URL) { open(DirectableRecording.load(screen: screen)) }

    /// Opens the same recording once more, after something went wrong. What you wanted to make of it stays.
    func tryAgain() {
        guard case .failed = stage, let recording else { return }
        let before = wanted
        open(recording)
        wanted = before
    }

    func close() {
        for task in [opening, building, exporting] { task?.cancel() }
        stopAsking()
        posting.close()
        pause()
        player.replaceCurrentItem(with: nil)
        stage = .library
        recording = nil
        file = nil
        isNew = false
        wanted = nil
        heard = nil
        timeline = nil
        loaded = nil
        problem = nil
        peek = nil
        exported = nil
        notes = []
        draft = ""
        move(to: 0)
        mouse = .empty
        forgetSteps()
        refresh()
    }

    private func load(_ item: DirectableRecording) async {
        await MicrophonePermission.askFirst()
        do {
            mouse = await Task.detached { MouseTrack.load(for: item) }.value
            try Task.checkCancellation()
            switch DirectingFile.find(forVideo: item.screen) {
            case .good(let saved): show(saved, new: false)
            case .newer:
                stage = .failed("These cuts were made with a newer version of the app. Update the app to open them. Nothing has been changed.")
            case .none, .unreadable:
                isNew = true
                let lines = try await listen(to: item, mouse: mouse)
                try Task.checkCancellation()
                heard = lines
                stage = .reading(1)
                startIfReady()
            }
        } catch {
            if !Task.isCancelled { stage = .failed(error.localizedDescription, error as? Transcriber.Problem) }
        }
    }

    /// You say what to make while the app is still listening, so nobody waits for the other.
    func choose(_ format: VideoFormat) {
        guard isNew, wanted == nil else { return }
        wanted = format
        startIfReady()
    }

    private func startIfReady() {
        guard let heard, let wanted, let recording else { return }
        // A file that can't be read is kept under another name. It may hold cuts you want back.
        DirectingFile.setAsideUnreadable(forVideo: recording.screen)
        let first = LocalCut.everything(lines: heard, hasFace: hasFace, format: wanted)
        let look = defaults.data(forKey: Self.lookKey).flatMap { try? JSONDecoder().decode(Look.self, from: $0) }?.checked ?? Look()
        show(DirectingFile(lines: heard, videos: [Video(id: 1, format: wanted, name: wanted.name, cuts: [first])], look: look), new: true)
    }

    private func show(_ file: DirectingFile, new: Bool) {
        self.file = file
        claude.look()
        lookForMusic()
        stage = .ready
        if new { save() }
        rebuildSoon(at: 0)
    }

    /// Turns the voice into lines.
    private func listen(to item: DirectableRecording, mouse: MouseTrack) async throws -> [TakeLine] {
        guard let voice = item.voice else { throw Transcriber.Problem.noSound }
        let awake = StayAwake("Writing down what you said")
        defer { withExtendedLifetime(awake) {} }
        let heard = try await hear(voice) { [weak self] done in
            Task { @MainActor [weak self] in
                guard let self, self.recording == item, self.heard == nil, case .reading = self.stage else { return }
                self.stage = .reading(done)
            }
        }
        let words = heard.map { SpokenWord(text: $0.text, start: $0.start + item.voiceOffset, end: $0.end + item.voiceOffset) }
        // Before version 1.1 the screen video started at the first change on screen and ended at the
        // last one. You may have talked before and after that.
        let screenEnd = try await AVURLAsset(url: item.screen).load(.duration).seconds
        let voiceEnd = try await AVURLAsset(url: voice).load(.duration).seconds + item.voiceOffset
        let lines = LineMaker.lines(words: words, mouse: mouse, beginning: item.voiceOffset, duration: max(screenEnd, voiceEnd))
        guard !lines.isEmpty else { throw Transcriber.Problem.nothingSaid }
        return lines
    }

    private func save() {
        guard let file, let recording else { return }
        do {
            try file.write(forVideo: recording.screen)
        } catch {
            problem = "This cut couldn't be saved: \(error.localizedDescription)"
        }
    }

    // MARK: - Asking Claude

    /// Your words only go to Claude when you press one of these four buttons, or the ones for your texts (see `PostModel`).
    func makeFirstCut() { ask(.firstCut) }

    func pitchBroll() { ask(.broll) }

    func findShorts() {
        if hasRoomForAVideo { ask(.shorts) }
    }

    /// Sends your notes. The current cut stays on screen until the next one is ready.
    func makeNextCut() {
        addNote(draft)
        draft = ""
        if !notes.isEmpty { ask(.notes(notes)) }
    }

    func stopAsking() {
        asking?.cancel()
        claude.stop()
        work = nil
    }

    private func ask(_ job: CutPrompt.Job) {
        guard let video, let old = cut else { return }
        let doing: Work = switch job {
        case .broll: .pitching
        case .shorts: .findingShorts
        case .firstCut, .notes: .cutting
        }
        let paused = currentShot.map { "\($0.line.id): \($0.line.label)" }
        ask(CutPrompt.text(job: job, lines: lines, clips: clips.filter(isThere), format: video.format, cut: old, rules: rules, pausedOn: paused, hasFace: hasFace),
            for: doing) { [weak self] reply in self?.take(reply, for: job, video: video.id, after: old) }
    }

    /// Asks your Claude one thing at a time. When you stop it, or go to another recording, nobody uses the answer.
    func ask(_ question: @autoclosure () -> String, for doing: Work, then use: @escaping @MainActor (CutReply) -> Void) {
        claude.look()
        guard work == nil, claudeReady, let recording else { return }
        problem = nil
        work = doing
        let question = question()
        asking = Task { [weak self, claude] in
            let answer: Result<CutReply, any Error>
            do { answer = .success(try await claude.reply(to: question)) } catch { answer = .failure(error) }
            guard let self, !Task.isCancelled, self.recording == recording else { return }
            self.work = nil
            switch answer {
            case .failure(let error): self.problem = error.localizedDescription
            case .success(let reply): use(reply)
            }
        }
    }

    private func take(_ reply: CutReply, for job: CutPrompt.Job, video id: Int, after old: Cut) {
        guard var file, let index = file.videos.firstIndex(where: { $0.id == id }) else { return }
        let material = file.material
        // Every video is made from the same lines, so a misheard word is put right in all of them.
        let right = CutCheck.putRight(reply.fixes, in: file.lines)
        if job == .shorts {
            var found = reply.shortVideos(lines: material, hasFace: hasFace, firstID: nextVideoID)
            guard !found.isEmpty else {
                problem = "Claude found no moment in this video that works by itself as a short."
                return
            }
            for i in found.indices { (found[i].captions, found[i].music) = (file.videos[index].captions, file.videos[index].music) }
            found[0].cuts[0].fixes = right.done
            file.lines = right.lines
            file.videos = Array((file.videos + found).prefix(Video.most))
            file.open = file.videos.firstIndex { $0.id == found[0].id } ?? index
        } else {
            guard var next = reply.cut(after: old, id: file.videos[index].cuts.count + 1, job: job, lines: material, hasFace: hasFace) else {
                problem = ClaudeConnector.Problem.noAnswer.localizedDescription
                return
            }
            file.lines = right.lines
            next.fixes = right.done
            if job == .broll {
                guard let place = file.videos[index].cuts.firstIndex(where: { $0.id == old.id }) else { return }
                file.videos[index].cuts[place].broll = next.broll
                file.videos[index].cuts[place].fixes += next.fixes
            } else {
                file.videos[index].cuts.append(next)
                file.videos[index].current = file.videos[index].cuts.count - 1
                file.open = index
            }
        }
        if case .notes(let sent) = job { notes.removeAll { sent.contains($0) } }
        taste.learn(reply.rule)
        forgetSteps()
        self.file = file
        changed(at: job == .broll ? time : 0)
    }

    private func changed(at t: Double, play: Bool = false, until end: Double? = nil) {
        peek = nil
        exported = nil
        save()
        rebuildSoon(at: t, play: play, until: end)
    }

    // MARK: - Directing

    func addNote(_ text: String) {
        let note = CutCheck.plain(text, limit: 600)
        guard !note.isEmpty, !notes.contains(note), notes.count < Self.maxNotes else { return }
        notes.append(note)
    }

    func removeNote(_ note: String) { notes.removeAll { $0 == note } }

    func keepThis() { react("Keep this moment as it is") }
    func thisDrags() { react("This drags, tighten it or lose it") }

    private func react(_ what: String) {
        guard let shot = currentShot else { return }
        addNote("\(what): “\(CutCheck.plain(shot.line.label, limit: 120))”")
    }

    func forget(_ rule: String) { taste.forget(rule) }

    // MARK: - Videos and cuts

    private var nextVideoID: Int { (videos.map(\.id).max() ?? 0) + 1 }

    private var hasRoomForAVideo: Bool {
        if videos.count >= Video.most { problem = "This recording already has \(Video.most) videos. Take one out first." }
        return videos.count < Video.most
    }

    func show(video id: Int) {
        guard var file, let index = file.videos.firstIndex(where: { $0.id == id }), index != file.open, exportProgress == nil else { return }
        file.open = index
        self.file = file
        changed(at: 0)
        posting.show()
    }

    func show(cut index: Int) {
        guard var file, let video, video.cuts.indices.contains(index), index != video.current, exportProgress == nil else { return }
        file.videos[file.open].current = index
        self.file = file
        changed(at: 0)
    }

    /// Another video from the same recording. It starts with everything you said.
    func addVideo(_ format: VideoFormat) {
        guard !isBusy, hasRoomForAVideo else { return }
        let same = videos.filter { $0.format == format }.count
        change { file in
            file.videos.append(Video(id: self.nextVideoID, format: format, name: same == 0 ? format.name : "\(format.name) \(same + 1)",
                                     cuts: [LocalCut.everything(lines: file.lines, hasFace: self.hasFace, format: format)]))
            file.open = file.videos.count - 1
        }
    }

    func rename(video id: Int, to name: String) {
        let name = CutCheck.plain(name, limit: 60)
        guard !name.isEmpty, videos.first(where: { $0.id == id })?.name != name else { return }
        change(at: time) { file in
            if let index = file.videos.firstIndex(where: { $0.id == id }) { file.videos[index].name = name }
        }
    }

    /// Takes a video and its cuts out of this recording. Finished videos in Finder stay.
    func remove(video id: Int) {
        guard videos.count > 1, !isBusy, let index = videos.firstIndex(where: { $0.id == id }) else { return }
        change { file in
            file.videos.remove(at: index)
            file.open = min(file.open > index ? file.open - 1 : file.open, file.videos.count - 1)
        }
    }

    // MARK: - Your own changes

    /// Changes the file, after remembering how it was.
    private func change(at t: Double = 0, play: Bool = false, until end: Double? = nil, _ body: (inout DirectingFile) -> Void) {
        guard var file else { return }
        let old = file
        body(&file)
        guard file != old else { return }
        past = Array((past + [old]).suffix(Self.maxUndo))
        future = []
        self.file = file
        (canUndo, canRedo) = (true, false)
        changed(at: t, play: play, until: end)
    }

    /// Changes the cut on screen. A cut that Claude made stays as it was: your first change to it
    /// starts a cut of your own.
    private func edit(at t: Double? = nil, play: Bool = false, until end: Double? = nil, _ body: (inout Cut) -> Void) {
        guard !isBusy, var mine = cut, let open = file?.open else { return }
        let old = mine
        body(&mine)
        guard mine != old else { return }
        change(at: t ?? time, play: play, until: end) { file in
            if !old.byHand {
                mine.id = file.videos[open].cuts.count + 1
                (mine.byHand, mine.said, mine.ask, mine.fixes) = (true, "Your own changes to cut \(old.id).", "", [])
                file.videos[open].cuts.append(mine)
                file.videos[open].current = file.videos[open].cuts.count - 1
            } else {
                file.videos[open].cuts[file.videos[open].current] = mine
            }
        }
    }

    func undo() { step(\.past, \.future) }
    func redo() { step(\.future, \.past) }

    private func step(_ from: ReferenceWritableKeyPath<DirectingModel, [DirectingFile]>, _ to: ReferenceWritableKeyPath<DirectingModel, [DirectingFile]>) {
        guard !isBusy, let file, var other = self[keyPath: from].popLast() else { return }
        self[keyPath: to].append(file)
        // A finished video and what goes with it are real files by now, and those stay as they are.
        for video in file.videos {
            if let index = other.videos.firstIndex(where: { $0.id == video.id }) { (other.videos[index].made, other.videos[index].post) = (video.made, video.post) }
        }
        self.file = other
        (canUndo, canRedo) = (!past.isEmpty, !future.isEmpty)
        changed(at: time)
    }

    private func forgetSteps() {
        (past, future) = ([], [])
        (canUndo, canRedo) = (false, false)
    }

    /// Changes one moment, or else the one under the player. It is then yours, so Claude leaves it alone.
    private func editMoment(_ line: String? = nil, at t: Double? = nil, play: Bool = false, until end: Double? = nil, _ body: (inout Shot) -> Void) {
        guard let index = line == nil ? moment?.index : cut?.shots.firstIndex(where: { $0.line == line }) else { return }
        edit(at: t, play: play, until: end) { cut in
            let old = cut.shots[index]
            body(&cut.shots[index])
            if cut.shots[index] != old { cut.shots[index].mine = true }
        }
    }

    func setLayout(_ layout: ShotLayout) { editMoment { $0.layout = layout } }
    func setZoom(_ zoom: Bool) { editMoment { $0.zoom = zoom } }
    /// These name their line, because you can still be typing when the player is somewhere else.
    func setTitle(_ title: String, of line: String) { editMoment(line) { $0.title = CutCheck.plain(title, limit: 48) } }
    func setChapter(_ name: String, of line: String) { editMoment(line) { $0.chapter = CutCheck.plain(name, limit: 48) } }

    /// Makes this moment start or end where the player is.
    func trimHere(_ side: Side) {
        guard let moment, let shot = currentShot else { return }
        let now = shot.takeTime(at: time)
        trim(side, to: side == .start ? now - moment.line.start : moment.line.end - now)
    }

    /// Takes a little more off one side, or gives a little back.
    func nudge(_ side: Side, by seconds: Double) {
        guard let moment else { return }
        trim(side, to: (side == .start ? moment.shot.head : moment.shot.tail) + seconds)
    }

    /// Then plays that side, so you hear whether it is right.
    private func trim(_ side: Side, to seconds: Double) {
        guard let moment, let begin = timeline?.shots.first(where: { $0.line.id == moment.line.id })?.start else { return }
        var new = moment.shot
        if side == .start { new.head = CutCheck.trim(seconds, other: new.tail, of: moment.line) } else { new.tail = CutCheck.trim(seconds, other: new.head, of: moment.line) }
        let end = begin + moment.line.trimmed(by: new).duration / new.speed
        let from = side == .start ? begin : max(begin, end - 1)
        editMoment(at: from, play: true, until: side == .start ? min(begin + 1.4, end) : end + 0.4) { ($0.head, $0.tail) = (new.head, new.tail) }
    }

    /// Swaps this moment with the one before it (-1) or after it (1).
    func move(by step: Int) {
        guard let index = moment?.index, let shots = cut?.shots, shots.indices.contains(index + step), let timeline else { return }
        let other = shots[index + step].line
        // The player goes along with the moment.
        let length = timeline.shots.filter { $0.line.id == other }.reduce(0) { $0 + $1.end - $1.start }
        edit(at: max(0, time + Double(step) * length)) { $0.shots.swapAt(index, index + step) }
    }

    /// Takes this moment out of the cut. It is then one of the lines that were left out.
    func cutOut() {
        guard let moment, (cut?.shots.count ?? 0) > 1 else { return }
        let start = timeline?.shots.first { $0.line.id == moment.line.id }?.start ?? time
        edit(at: start) { $0.shots.remove(at: moment.index) }
    }

    func putBack(_ line: TakeLine) {
        edit { [self] in $0 = LocalCut.puttingBack(line, into: $0, lines: lines, hasFace: hasFace, format: video?.format ?? .tall) }
    }

    /// Puts the words of a line right, in every video.
    func setWords(of id: String, to text: String) {
        change(at: time) { file in
            guard let index = file.lines.firstIndex(where: { $0.id == id }) else { return }
            file.lines[index].words = WordMaker.rewritten(file.lines[index].words, to: CutCheck.plain(text, limit: 400))
        }
    }

    // MARK: - Pictures

    /// Yes or no to an idea. It is part of the cut it was pitched for, so that cut keeps it.
    func toggleUse(_ item: Broll) {
        changeCut { cut in
            if let index = cut.broll.firstIndex(where: { $0.line == item.line }) { cut.broll[index].use.toggle() }
        }
    }

    private func changeCut(_ body: (inout Cut) -> Void) {
        guard !isBusy, let open = file?.open, let current = video?.current else { return }
        change(at: time) { body(&$0.videos[open].cuts[current]) }
    }

    /// Plays just this idea in place, then stops.
    func watch(_ item: Broll) {
        guard let shot = timeline?.shots.first(where: { $0.line.id == item.line }), let last = timeline?.shots.last(where: { $0.line.id == item.line }) else { return }
        peek = item.line
        rebuildSoon(at: shot.start, play: true, until: last.end)
    }

    /// Copies files that you picked into the project. A clip can go straight onto an idea.
    func add(_ files: [URL], for idea: Broll? = nil) {
        guard let recording, let project, !files.isEmpty else { return }
        problem = nil
        adding += files.count
        Task { [weak self] in
            for file in files {
                let result: Result<(OwnFiles.Kind, String, seconds: Double, hasSound: Bool), any Error> = await Task.detached {
                    // A dropped file is only open to the app between these two lines.
                    let opened = file.startAccessingSecurityScopedResource()
                    defer { if opened { file.stopAccessingSecurityScopedResource() } }
                    do {
                        guard let kind = OwnFiles.kind(of: file) else {
                            throw OwnFiles.Refused(why: "\(file.lastPathComponent) can't be used. Drop a video (.mov or .mp4) or a song (.mp3, .m4a or .wav).")
                        }
                        if kind == .clip { _ = try await OwnFiles.look(at: file) }
                        let name = try OwnFiles.add(file, as: kind, in: project)
                        guard kind == .clip, let copy = OwnFiles.find(name, .clip, in: project) else { return .success((kind, name, 0, true)) }
                        let about = try await OwnFiles.look(at: copy)
                        return .success((kind, name, about.seconds, about.hasSound))
                    } catch {
                        return .failure(error)
                    }
                }.value
                guard let self else { return }
                self.adding -= 1
                guard self.recording == recording, self.file != nil else { continue }
                switch result {
                case .failure(let error): self.problem = error.localizedDescription
                case .success((.music, let name, _, _)):
                    self.lookForMusic()
                    self.setMusic(name)
                case .success((.clip, let name, let seconds, let hasSound)): self.keep(name, seconds: seconds, hasSound: hasSound, for: idea)
                }
            }
        }
    }

    private func keep(_ name: String, seconds: Double, hasSound: Bool, for idea: Broll?) {
        if !clips.contains(where: { $0.file == name }) {
            guard clips.count < Clip.most else {
                problem = "This recording already has \(Clip.most) clips. Take one out first."
                return
            }
            let number = (clips.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
            change(at: time) { $0.clips.append(Clip(id: "c\(number)", file: name, seconds: seconds, hasSound: hasSound)) }
        }
        if let idea, let clip = clips.first(where: { $0.file == name }) { cover(idea.line, with: clip) }
    }

    /// What is in a clip, in your words. It is the only thing Claude knows about it.
    func describe(_ clip: Clip, as about: String) {
        change(at: time) { file in
            if let index = file.clips.firstIndex(where: { $0.id == clip.id }) { file.clips[index].about = CutCheck.plain(about, limit: 120) }
        }
    }

    /// Takes a clip out of this recording's videos. The copy in the project stays.
    func remove(_ clip: Clip) {
        guard !isBusy else { return }
        change(at: time) { file in
            var new = file
            new.clips.removeAll { $0.id == clip.id }
            // A cut that was nothing but this clip can't go on without it.
            if let checked = new.checked, checked.videos.count == file.videos.count, zip(checked.videos, file.videos).allSatisfy({ $0.cuts.count == $1.cuts.count }) {
                file = checked
            } else {
                problem = "One of your cuts is only this clip, so it has to stay."
            }
        }
    }

    /// Shows a clip over a line while your voice carries on.
    func cover(_ line: String, with clip: Clip) {
        edit { [self] cut in
            let idea = cut.broll.first { $0.line == line && $0.kind == .film }?.idea
            cut.broll.removeAll { $0.line == line }
            // This text goes to Claude with your next notes, so it never holds the file's name.
            let own = clip.about.isEmpty ? Broll(line: line, kind: .film, idea: "", clip: clip.id).label : clip.about
            cut.broll.append(Broll(line: line, kind: .film, idea: idea ?? own, use: true, clip: clip.id))
            cut.broll = CutCheck.broll(cut.broll, lines: file?.material ?? [])
        }
    }

    /// Takes the picture off a line, so your normal picture is back.
    func uncover(_ line: String) { edit { $0.broll.removeAll { $0.line == line } } }

    /// Plays a clip by itself, with its own sound, after the moment under the player.
    func playNext(_ clip: Clip) {
        guard let current = moment?.line.id, current != clip.id else { return }
        edit { cut in
            cut.shots.removeAll { $0.line == clip.id }
            let place = cut.shots.firstIndex { $0.line == current } ?? cut.shots.count - 1
            cut.shots.insert(Shot(line: clip.id, layout: .face, mine: true), at: place + 1)
        }
    }

    // MARK: - Look and sound

    /// How the words look, in all videos of this recording. The next recording starts with it too.
    func setLook(_ look: Look) {
        let look = look.checked
        change(at: time) { $0.look = look }
        if let data = try? JSONEncoder().encode(look) { defaults.set(data, forKey: Self.lookKey) }
    }

    private func changeVideo(_ body: (inout Video) -> Void) {
        guard let open = file?.open else { return }
        change(at: time) { body(&$0.videos[open]) }
    }

    func setCaptions(_ on: Bool) { changeVideo { $0.captions = on } }

    /// Music for the video on screen. nil turns it off.
    func setMusic(_ track: String?) {
        changeVideo { video in video.music = track.flatMap { Music(track: $0, loudness: video.music?.loudness ?? Music.usual).checked } }
    }

    func setMusic(loudness: Double) { changeVideo { $0.music?.loudness = min(max(loudness, 0), 1) } }

    /// The files that a video uses besides the recording. What is gone is simply left out.
    static func extras(for video: Video, look: Look, clips: [Clip], in project: Project?) -> Extras {
        var extras = Extras(look: look, captions: video.captions)
        for clip in clips { extras.clips[clip.id] = project.flatMap { OwnFiles.find(clip.file, .clip, in: $0) } }
        if let music = video.music {
            let bed = Bed.named(music.track)
            let song = bed == nil ? project.flatMap { OwnFiles.find(music.track, .music, in: $0) } : bed?.url
            extras.song = song.map { Extras.Song(file: $0, loop: bed?.loop, loudness: music.loudness) }
        }
        if look.sounds { for effect in Soundtrack.Effect.allCases { extras.sounds[effect] = effect.url } }
        return extras
    }

    // MARK: - Playing

    func togglePlay() {
        if isPlaying {
            pause()
            return
        }
        guard timeline != nil else { return }
        let start = time >= duration - 0.05 ? 0 : time
        if peek != nil {
            // Done trying out an idea: back to the cut as it is.
            peek = nil
            rebuildSoon(at: start, play: true)
        } else {
            if start != time { seek(to: start) }
            play()
        }
    }

    private func play(until end: Double? = nil) {
        stopAt = end
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
        stopAt = nil
    }

    private func move(to t: Double) {
        time = t
        let now = timeline?.index(at: t)
        if now != here { here = now }
    }

    func seek(to t: Double) {
        move(to: min(max(0, t), max(0, duration - 0.02)))
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Goes to the start of the moment before (-1) or after (1) this one.
    func jump(_ step: Int) {
        guard let timeline, let index = timeline.index(at: time) else { return }
        pause()
        // Well into a moment, going back first goes to its own start.
        let back = step < 0 && time - timeline.shots[index].start > 0.6
        seek(to: timeline.shots[min(max(back ? index : index + step, 0), timeline.shots.count - 1)].start)
    }

    private func tick(_ now: Double) {
        guard isPlaying, now.isFinite else { return }
        move(to: min(now, duration))
        if now >= min(stopAt ?? duration, duration) - 0.05 { pause() }
    }

    private func rebuildSoon(at t: Double, play: Bool = false, until end: Double? = nil) {
        building?.cancel()
        building = Task { [weak self] in await self?.rebuild(at: t, play: play, until: end) }
    }

    private func plan(for video: Video, _ cut: Cut, _ extras: Extras, forExport: Bool = false) -> CutTimeline {
        let there = clips.filter { extras.clips[$0.id] != nil }
        return CutTimeline(cut: cut, lines: lines + there.map(\.line), format: video.format, hasFace: hasFace, look: look, peek: forExport ? nil : peek,
                           forExport: forExport)
    }

    /// Lines the player up with the cut on screen.
    private func rebuild(at t: Double, play: Bool = false, until end: Double? = nil) async {
        guard let video, let cut, let recording else { return }
        let extras = Self.extras(for: video, look: look, clips: clips, in: project)
        do {
            let made = try await CutAssembler.assemble(plan(for: video, cut, extras), recording: recording, mouse: mouse, extras: extras)
            guard !Task.isCancelled, self.recording == recording else { return }
            let new = Loaded(recording: recording.screen, format: video.format, shots: made.timeline.shots, song: extras.song?.file,
                             sounds: extras.sounds.isEmpty ? [] : Soundtrack.effects(in: made.timeline).map(\.t))
            timeline = made.timeline
            if new == loaded, !play, let item = player.currentItem {
                item.videoComposition = made.video
                item.audioMix = made.sound
                if !isPlaying { seek(to: time) }
                return
            }
            pause()
            loaded = new
            player.replaceCurrentItem(with: made.playerItem())
            seek(to: t)
            if play { self.play(until: end) }
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    // MARK: - The finished video

    /// The video on screen is finished, and nothing in it has changed since.
    var isMade: Bool {
        guard let file, let video, let made = video.made, project?.finished(video) != nil else { return false }
        return made.fingerprint == file.fingerprint(of: video)
    }

    /// A video of this recording as it is now, with everything around it. You may have gone to another recording by then.
    func saved(_ id: Int, of recording: DirectableRecording) -> (file: DirectingFile, video: Video)? {
        let file = self.recording?.screen == recording.screen ? self.file : nil
        guard let file = file ?? DirectingFile.load(forVideo: recording.screen), let video = file.videos.first(where: { $0.id == id }) else { return nil }
        return (file, video)
    }

    /// Changes what belongs to a finished video, such as its texts. The cut stays the same, so the player goes on and there is nothing to undo.
    func keep(_ id: Int, of recording: DirectableRecording, _ body: (inout Video) -> Void) {
        guard let (old, _) = saved(id, of: recording), let index = old.videos.firstIndex(where: { $0.id == id }) else { return }
        var new = old
        body(&new.videos[index])
        guard new != old else { return }
        if self.recording?.screen == recording.screen, file != nil {
            file = new
            save()
        } else {
            try? new.write(forVideo: recording.screen)
        }
    }

    func export() {
        guard exportProgress == nil, let project, let file, let video, let cut, let recording else { return }
        pause()
        problem = nil
        exported = nil
        let url: URL
        do { url = try project.place(for: video, cut: cut.id, of: recording) } catch {
            problem = error.localizedDescription
            return
        }
        exportProgress = 0
        let extras = Self.extras(for: video, look: look, clips: clips, in: project)
        let plan = plan(for: video, cut, extras, forExport: true)
        // Earlier recordings have one name for each cut, so the video from before goes to the Bin.
        let old = project.isEarlier ? bin : nil
        // What it is like now. You can change the cut while the video is being made.
        let made = Video.Made(file: url.lastPathComponent, fingerprint: file.fingerprint(of: video), chapters: plan.chapterList ?? "")
        exporting = Task { [weak self] in
            guard await self?.makeVideo(plan, extras, of: recording, at: url, old: old) == true, let self else { return }
            self.keep(video.id, of: recording) { $0.made = made }
            self.posting.add(video: video.id)
        }
    }

    /// Returns false when there is no video, because something went wrong or because you stopped it.
    private func makeVideo(_ plan: CutTimeline, _ extras: Extras, of recording: DirectableRecording, at url: URL, old bin: Bin?) async -> Bool {
        let awake = StayAwake("Making a video")
        defer { withExtendedLifetime(awake) {} }
        var failure: (any Error)?
        do {
            let made = try await CutAssembler.assemble(plan, recording: recording, mouse: mouse, extras: extras)
            try await CutExporter.export(made, to: url, old: bin) { [weak self] done in
                Task { @MainActor [weak self] in
                    guard let self, let before = self.exportProgress else { return }
                    self.exportProgress = max(before, done)
                }
            }
        } catch {
            failure = error
        }
        exportProgress = nil
        guard !Task.isCancelled, self.recording == recording else { return false }
        if let failure {
            problem = failure.localizedDescription
            return false
        }
        isExportPrivate = Drive(of: url).advice.isEmpty
        exported = url
        return true
    }

    func cancelExport() { exporting?.cancel() }

    /// Before the app quits: waits for the video that is being made, and for the folder that it goes in.
    func finishUp() async {
        await exporting?.value
        await posting.settle()
    }

    /// Where the finished video is, in words.
    var exportedPlace: String {
        guard let exported, project?.isEarlier == false else { return "It's next to your recording" }
        return "It's in this project, under \(exported.deletingLastPathComponent().lastPathComponent)"
    }

    func showExported() {
        if let exported { NSWorkspace.shared.activateFileViewerSelecting([exported]) }
    }

    /// The parts of a full-size video, ready to paste in the description on YouTube.
    func copyChapters() {
        guard let list = timeline?.chapterList else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(list, forType: .string)
    }
}
