import CoreGraphics
import Foundation

/// Where the mouse was and what it clicked during the whole take. Points go from 0 to 1 across
/// the recorded screen (top-left origin); times are on the screen video's clock.
struct MouseTrack: Sendable, Equatable {
    var samples: [TakeClick] = []
    var clicks: [TakeClick] = []
    /// How wide the recorded screen is in the Mac's own points. A big monitor has more of them, so
    /// its text comes out smaller in the picture.
    var across = 1512.0

    static let empty = MouseTrack()

    init() {}

    init(log: CursorLog) {
        let w = log.display.width, h = log.display.height
        guard w.isFinite, h.isFinite, w > 0, h > 0 else { return }
        across = w
        func point(_ t: Double, _ x: Double, _ y: Double) -> TakeClick? {
            guard t.isFinite, x.isFinite, y.isFinite else { return nil }
            return TakeClick(t: t, x: x / w, y: y / h)
        }
        samples = log.samples.compactMap { point($0.t, $0.x, $0.y) }.sorted { $0.t < $1.t }
        clicks = log.clicks.filter { $0.phase == .down }.compactMap { point($0.t, $0.x, $0.y) }
            .filter { (0...1).contains($0.x) && (0...1).contains($0.y) }.sorted { $0.t < $1.t }
    }

    /// Where the mouse went in a recording. Empty when nobody wrote that down.
    static func load(for recording: DirectableRecording) -> MouseTrack {
        (try? CursorLog.load(from: CursorLog.url(forVideo: recording.screen))).map { MouseTrack(log: $0) } ?? .empty
    }

    /// The pointer counts as showing something when it travels this share of the screen.
    static let travel = 0.08
    /// It rests when it stays this close to one place for this many seconds.
    static let near = 0.06
    static let stay = 0.5

    /// Where the pointer stopped between two moments, if it travelled: probably the things being
    /// shown. When it kept moving all along, this is the middle of where it went.
    func rests(from start: Double, to end: Double) -> [TakeClick] {
        let moves = samples.filter { $0.t >= start && $0.t <= end && (0...1).contains($0.x) && (0...1).contains($0.y) }
        let far = zip(moves, moves.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
        guard let begin = moves.first?.t, end > begin, far >= Self.travel else { return [] }
        /// The mouse is only logged while it moves, so it was at each place until the next entry.
        func middle(_ part: Range<Int>) -> TakeClick {
            var x = 0.0, y = 0.0, total = 0.0
            for i in part {
                let time = max((i + 1 < moves.count ? moves[i + 1].t : end) - moves[i].t, 0.001)
                x += moves[i].x * time
                y += moves[i].y * time
                total += time
            }
            return TakeClick(t: moves[part.lowerBound].t, x: x / total, y: y / total)
        }
        var rests: [TakeClick] = []
        var first = 0
        while first < moves.count {
            let next = moves[first...].firstIndex { hypot($0.x - moves[first].x, $0.y - moves[first].y) > Self.near } ?? moves.count
            if (next < moves.count ? moves[next].t : end) - moves[first].t >= Self.stay { rests.append(middle(first..<next)) }
            first = next
        }
        return rests.isEmpty ? [middle(0..<moves.count)] : rests
    }

    /// The pointer's place at a moment, or nil when it was on another screen or never logged.
    func position(at t: Double) -> CGPoint? {
        guard let first = samples.first, let last = samples.last else { return nil }
        let place: CGPoint
        if t <= first.t {
            place = CGPoint(x: first.x, y: first.y)
        } else if t >= last.t {
            place = CGPoint(x: last.x, y: last.y)
        } else {
            var low = 0, high = samples.count - 1
            while high - low > 1 {
                let mid = (low + high) / 2
                if samples[mid].t <= t { low = mid } else { high = mid }
            }
            let a = samples[low], b = samples[high]
            let gap = b.t - a.t
            // The mouse is only logged while it moves, so after a long rest it moves at the end.
            let p = gap > 0.15 ? max(0, (t - (b.t - 0.05)) / 0.05) : (gap > 0 ? (t - a.t) / gap : 1)
            place = CGPoint(x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p)
        }
        return (-0.01...1.01).contains(place.x) && (-0.01...1.01).contains(place.y) ? place : nil
    }
}

/// One shot placed on the finished video's clock.
struct RenderShot: Sendable, Equatable {
    /// Without what was taken off its start and end.
    var line: TakeLine
    var layout: ShotLayout
    var zoom = false
    var speed = 1.0
    /// Seconds in the finished video.
    var start: Double
    var end: Double
    /// The approved (or previewed) b-roll over this shot.
    var broll: Broll?
    /// The camera was on during this shot.
    var hasFace = true
    /// What the view went in on just before this shot. It carries on from there, without a jump.
    var earlier: [TakeClick] = []
    /// What the shot before this one had gone in on, when this one goes back out.
    var leaving: [TakeClick] = []
    /// When this stretch of talking without a jump began, in seconds of the finished video.
    var run = 0.0
    /// A bit closer on your face than the shot before it, so a jump in what you said looks meant.
    var closer = false
    /// Your small picture is in the left corner, because something is shown in the right one.
    var boxOnLeft = false
    /// The rest of a line, after a clip over its start that was shorter than the line.
    var continues = false

    /// Where the shot ends in the take. Shots last whole frames, so this can be a hair away from
    /// the line's own end. That way your voice is never stretched just to fit the frames.
    var takeEnd: Double { line.start + (end - start) * speed }

    /// The take's time at a moment of the finished video.
    func takeTime(at t: Double) -> Double { min(takeEnd, line.start + max(0, t - start) * speed) }

    /// The clip that is seen, by itself or over your voice. Empty when there is none.
    var clip: String { line.isClip ? line.id : (broll?.clip ?? "") }
    /// Something else fills the whole picture: a clip, a close-up, or a shot still to film.
    var isCovered: Bool { line.isClip || broll.map { $0.kind != .graphic } ?? false }
    /// A drawn picture. In a split it takes the screen's place next to you, else the whole frame.
    var graphic: Broll? { line.isClip || broll?.kind != .graphic ? nil : broll }
    var isBeside: Bool { graphic != nil && layout == .split && hasFace }

    /// True when the picture comes from the screen video.
    var showsScreen: Bool { isCovered ? broll?.kind == .closeup && !line.isClip : layout != .face || !hasFace }
    /// True when your face is in the picture: full frame, beside the screen or in the small box.
    var showsFace: Bool { !isCovered && hasFace && layout != .alone }

    /// Carries on from the shot before it where the two belong together.
    mutating func follow(_ last: RenderShot) {
        guard !isCovered, !last.isCovered, !line.isClip, !last.line.isClip else { return }
        let gap = line.start - last.takeEnd
        if layout == .face, last.layout == .face {
            let unbroken = abs(gap) < 0.06
            closer = unbroken ? last.closer : !last.closer
            if unbroken { run = last.run }
        }
        guard last.zoom, last.layout != .face, layout != .face, gap > -0.06, gap < 6 else { return }
        if zoom { earlier = last.earlier + last.line.places } else { leaving = last.earlier + last.line.places }
    }
}

/// Words on top of the picture for a few seconds.
struct Sign: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// The title a video opens with.
        case opening
        case title
        /// A new part of a full-size video, with its number.
        case chapter(Int)
        /// Your name and what you do.
        case name
    }

    var kind: Kind
    var text: String
    var small = ""
    var start: Double
    var end: Double
    /// Down in the picture, because your face is up there.
    var low = false
    /// Out of its usual place, because you show something there.
    var aside = false

    /// Where the name of a step or a part can be. A long one takes nearly all of this.
    func place(in format: VideoFormat) -> CGRect {
        format == .tall
            ? CGRect(x: 72, y: aside ? 970 : 158, width: 936, height: 107)
            : CGRect(x: 96, y: low || aside ? 773 : 72, width: 1100, height: 95)
    }
}

/// A cut laid out in time, on whole frames.
struct CutTimeline: Sendable, Equatable {
    struct Chapter: Sendable, Equatable {
        var name: String
        var start: Double
    }

    static let fps = 30.0
    var format = VideoFormat.tall
    var shots: [RenderShot] = []
    var signs: [Sign] = []
    var chapters: [Chapter] = []
    var duration: Double { shots.last?.end ?? 0 }

    /// `lines` also holds the clips that may be in the cut. `peek` shows one b-roll idea that isn't
    /// approved yet. Shots you still have to film are left out of an export: the video then shows
    /// the normal shot.
    init(cut: Cut, lines: [TakeLine], format: VideoFormat = .tall, hasFace: Bool, look: Look = Look(), peek: String? = nil, forExport: Bool = false) {
        self.format = format
        let byID = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var frame = 0.0
        for shot in cut.shots {
            guard let line = byID[shot.line]?.trimmed(by: shot), line.duration > 0 else { continue }
            let frames = max(1, (line.duration / shot.speed * Self.fps).rounded())
            var idea = cut.broll.first { $0.line == line.id && ($0.use || $0.line == peek) }
            let clip = idea.flatMap { byID[$0.clip] }
            if clip == nil { idea?.clip = "" }
            if forExport, idea?.kind == .film, clip == nil { idea = nil }
            var next = RenderShot(line: line, layout: hasFace ? shot.layout : .alone, zoom: shot.zoom && line.isDemo, speed: shot.speed,
                                  start: frame / Self.fps, end: (frame + frames) / Self.fps, broll: idea, hasFace: hasFace, run: frame / Self.fps)
            frame += frames
            // A clip that is over before the line is gives the picture back for the rest of it.
            if let clip, next.end - next.start - clip.duration > 0.4 {
                var rest = next
                next.end = next.start + (clip.duration * Self.fps).rounded(.down) / Self.fps
                (rest.start, rest.run, rest.broll, rest.continues) = (next.end, next.end, nil, true)
                rest.line.start = next.takeEnd
                rest.line.clicks.removeAll { $0.t < rest.line.start }
                if let last = shots.last { next.follow(last) }
                shots += [next, rest]
                continue
            }
            if let last = shots.last { next.follow(last) }
            shots.append(next)
        }
        putUpSigns(cut, look: look)
    }

    func shot(at t: Double) -> RenderShot? { index(at: t).map { shots[$0] } }

    func index(at t: Double) -> Int? { shots.isEmpty ? nil : shots.lastIndex { $0.start <= t + 0.0005 } ?? 0 }

    /// The shot that the picture glides from at the start of this one. nil after a hard cut.
    func before(_ index: Int) -> RenderShot? {
        guard index > 0, !shots[index].isCovered, !shots[index - 1].isCovered else { return nil }
        return shots[index - 1]
    }

    /// How far the glide into a shot has come, from 0 to 1.
    func glide(_ index: Int, at t: Double) -> Double {
        let shot = shots[index]
        return Framing.ease((t - shot.start) / min(Stage.glide, (shot.end - shot.start) / 2))
    }

    /// 1 while the picture makes room for the title that the video opens with, then down to 0.
    func opening(at t: Double) -> Double {
        guard let sign = signs.first, sign.kind == .opening else { return 0 }
        return Framing.ease((sign.end - t) / 0.6)
    }

    /// How the picture is arranged at a moment.
    func stage(_ index: Int, at t: Double) -> Stage {
        let shot = shots[index], p = glide(index, at: t), open = opening(at: t)
        var stage = Stage.of(shot, in: format)
        if p < 1, let old = before(index) { stage = .between(.of(old, in: format), stage, p) }
        return open > 0 && shot.layout == .face && shot.showsFace ? .between(stage, .card(format), open) : stage
    }

    /// Keeps the small box with your face, and the words on top, off what you show.
    mutating func makeWay(screen: CGSize, across: Double) {
        guard screen.width > 0, screen.height > 0 else { return }
        /// Where the pointer clicks or stops, in the finished picture.
        func spots(_ shot: RenderShot) -> [TakeClick] {
            let stage = Stage.of(shot, in: format)
            return shot.line.places.map { place in
                let view = Framing.view(for: shot, on: stage, format: format, screen: screen, across: across, at: place.t)
                let at = Framing.onFrame(CGPoint(x: place.x, y: place.y), view: view, pane: stage.pane, screen: screen)
                return TakeClick(t: place.t, x: at.x, y: at.y)
            }
        }
        // The box goes to the other corner, and stays there until you fill the picture again.
        var left = false
        for i in shots.indices where format == .wide {
            if shots[i].layout == .face { left = false }
            func hides(_ left: Bool) -> Bool {
                var shot = shots[i]
                shot.boxOnLeft = left
                let box = Stage.of(shot, in: format).face.insetBy(dx: -30, dy: -30)
                return spots(shot).contains { box.contains(CGPoint(x: $0.x, y: $0.y)) }
            }
            if shots[i].layout == .screen, shots[i].showsFace, hides(left), !hides(!left) { left.toggle() }
            shots[i].boxOnLeft = left
        }
        // The name of a step or a part goes from the top of the screen to the bottom of it.
        for i in signs.indices where !signs[i].low && signs[i].kind != .opening {
            let sign = signs[i], seen = shots.filter { $0.start < sign.end && $0.end > sign.start && $0.showsScreen }
            func hides(_ aside: Bool) -> Bool {
                var moved = sign
                moved.aside = aside
                let words = moved.place(in: format).insetBy(dx: -30, dy: -30)
                return seen.contains { shot in
                    if shot.layout == .screen, shot.showsFace, Stage.of(shot, in: format).face.intersects(words) { return true }
                    let from = shot.takeTime(at: sign.start) - 0.3, to = shot.takeTime(at: sign.end) + 0.3
                    return spots(shot).contains { $0.t > from && $0.t < to && words.contains(CGPoint(x: $0.x, y: $0.y)) }
                }
            }
            if hides(false), !hides(true) { signs[i].aside = true }
        }
    }

    // MARK: Words on top

    private mutating func putUpSigns(_ cut: Cut, look: Look) {
        let words = Dictionary(cut.shots.map { ($0.line, $0) }, uniquingKeysWith: { a, _ in a })
        for shot in shots {
            guard format == .wide, !shot.continues, let name = words[shot.line.id]?.chapter, !name.isEmpty else { continue }
            chapters.append(Chapter(name: name, start: shot.start))
        }
        for (i, shot) in shots.enumerated() {
            // A drawn picture has words of its own.
            guard let said = words[shot.line.id], shot.graphic == nil, !shot.continues else { continue }
            let low = shot.layout == .face && shot.showsFace
            if i == 0, !said.title.isEmpty {
                putUp(.opening, said.title, at: 0, for: 4, low: low)
            } else if chapters.count > 1, let part = chapters.firstIndex(where: { $0.start == shot.start }) {
                putUp(.chapter(part + 1), said.chapter, at: shot.start + 0.15, for: 3.4, low: low)
            } else if !said.title.isEmpty || !said.chapter.isEmpty {
                putUp(.title, said.title.isEmpty ? said.chapter : said.title, at: shot.start + 0.1, for: 3.2, low: low)
            }
        }
        if format == .wide, !look.name.isEmpty { introduce(look) }
    }

    private mutating func putUp(_ kind: Sign.Kind, _ text: String, at start: Double, for length: Double, low: Bool) {
        // It is gone before something else fills the picture, and before the next words come.
        let cover = shots.first { $0.start > start && ($0.isCovered || $0.graphic != nil) }?.start ?? duration
        var end = min(start + length, cover, duration)
        // The first title makes way when the picture changes, once there was time to read it.
        if kind == .opening, let next = shots.first(where: { $0.layout != shots[0].layout })?.start, next >= 2.4 { end = min(end, next) }
        guard end - start >= 1.2 else { return }
        if let last = signs.last, last.end > start - 0.1 {
            signs[signs.count - 1].end = start - 0.1
            if signs[signs.count - 1].end - last.start < 1 { signs.removeLast() }
        }
        signs.append(Sign(kind: kind, text: text, start: start, end: end, low: low))
    }

    /// Your name, once, at the first good moment: your face is there and nothing else is.
    private mutating func introduce(_ look: Look) {
        let moments = (shots.map { $0.start + 0.6 } + signs.map { $0.end + 0.3 }).sorted()
        for length in [4.4, 2.8] {
            for start in moments where start + length <= duration {
                let end = start + length
                let calm = shots.allSatisfy { $0.end <= start || $0.start >= end || ($0.layout == .face && $0.showsFace && $0.graphic == nil) }
                    && signs.allSatisfy { $0.end <= start || $0.start >= end }
                guard calm else { continue }
                signs.append(Sign(kind: .name, text: look.name, small: look.role, start: start, end: end, low: true))
                signs.sort { $0.start < $1.start }
                return
            }
        }
    }

    /// The parts, ready to paste in the description on YouTube. YouTube wants the first at 0:00, at
    /// least three of them, and ten seconds for each. nil when there are too few.
    var chapterList: String? {
        var good: [Chapter] = []
        for chapter in chapters {
            if good.isEmpty, chapter.start >= 10 { good.append(Chapter(name: "Intro", start: 0)) }
            if good.isEmpty { good.append(Chapter(name: chapter.name, start: 0)) } else if chapter.start - (good.last?.start ?? 0) >= 10 { good.append(chapter) }
        }
        if let last = good.last, good.count > 1, duration - last.start < 10 { good.removeLast() }
        guard good.count >= 3 else { return nil }
        return good.map { "\(Self.clock($0.start)) \($0.name)" }.joined(separator: "\n")
    }

    /// "4:05", or "1:04:05" after an hour, the way YouTube wants it.
    static func clock(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Captions: a few words at a time, with the word being said picked out.
enum Captions {
    /// How much is on screen at once. There is more room in a full-size video.
    static func most(_ format: VideoFormat) -> (words: Int, letters: Int) { format == .wide ? (7, 38) : (4, 22) }

    static func groups(_ words: [SpokenWord], for format: VideoFormat = .tall) -> [[SpokenWord]] {
        let most = most(format)
        var groups: [[SpokenWord]] = []
        var letters = 0
        for word in words {
            if let group = groups.last, let last = group.last, group.count < most.words,
               letters + word.text.count + 1 <= most.letters, !(endsPhrase(last.text) && group.count > 1) {
                groups[groups.count - 1].append(word)
                letters += word.text.count + 1
            } else {
                groups.append([word])
                letters = word.text.count
            }
        }
        return groups
    }

    /// A comma or a full stop is a good place to go on to the next few words.
    private static func endsPhrase(_ word: String) -> Bool { word.last.map { ".,;:!?".contains($0) } ?? false }

    /// The words on screen at a moment of the take, and which of them is being said.
    static func current(_ words: [SpokenWord], for format: VideoFormat = .tall, at t: Double) -> (words: [String], active: Int)? {
        let all = groups(words, for: format)
        guard let group = all.last(where: { ($0.first?.start ?? .infinity) <= t + 0.08 }) ?? all.first else { return nil }
        return (group.map(\.text), group.lastIndex { $0.start <= t + 0.04 } ?? 0)
    }
}
