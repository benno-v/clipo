import CoreGraphics
import Foundation

/// The shape of a finished video.
enum VideoFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    /// 16:9, a normal YouTube video.
    case wide
    /// 9:16, a short.
    case tall

    var id: String { rawValue }
    var name: String { self == .wide ? "Full size" : "Short" }
    var size: CGSize { self == .wide ? CGSize(width: 1920, height: 1080) : CGSize(width: 1080, height: 1920) }
}

/// How the picture is arranged during one shot.
enum ShotLayout: String, Codable, Sendable, CaseIterable {
    /// The screen and your face, both big: next to each other, or in a short above each other.
    case split
    /// The screen over the whole picture, with you in a small box.
    case screen
    /// Only your face.
    case face
    /// Only the screen.
    case alone
}

/// One line of the take, or one of your own clips, as it appears in a cut.
struct Shot: Codable, Sendable, Equatable {
    var line: String
    var layout: ShotLayout
    /// Go in close on what gets clicked or pointed at.
    var zoom = false
    /// Words shown on screen, usually empty.
    var title = ""
    var speed = 1.0
    /// A new part of a full-size video starts here, with this name. Usually empty.
    var chapter = ""
    /// Seconds that you took off the start and the end. Below 0 there is a little more instead.
    var head = 0.0
    var tail = 0.0
    /// You set this shot by hand, so Claude leaves it alone unless you say otherwise.
    var mine = false

    static let speedRange: ClosedRange<Double> = 0.8...1.5
    /// The most that can be added to a line, and the least that has to stay of it.
    static let mostExtra = 1.0, leastLeft = 0.3
}

extension Shot {
    private enum CodingKeys: String, CodingKey { case line, layout, zoom, title, speed, chapter, head, tail, mine }

    /// Files from before version 2 don't have every value.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(line: try c.decode(String.self, forKey: .line), layout: try c.decode(ShotLayout.self, forKey: .layout),
                  zoom: c.value(.zoom, or: false), title: c.value(.title, or: ""), speed: c.value(.speed, or: 1), chapter: c.value(.chapter, or: ""),
                  head: c.value(.head, or: 0), tail: c.value(.tail, or: 0), mine: c.value(.mine, or: false))
    }

    /// Only what isn't the usual. This is also what Claude reads, so it stays short.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(line, forKey: .line)
        try c.encode(layout, forKey: .layout)
        if zoom { try c.encode(zoom, forKey: .zoom) }
        if !title.isEmpty { try c.encode(title, forKey: .title) }
        if speed != 1 { try c.encode(speed, forKey: .speed) }
        if !chapter.isEmpty { try c.encode(chapter, forKey: .chapter) }
        if head != 0 { try c.encode(head, forKey: .head) }
        if tail != 0 { try c.encode(tail, forKey: .tail) }
        if mine { try c.encode(mine, forKey: .mine) }
    }
}

extension KeyedDecodingContainer {
    /// A value that may be missing or odd.
    func value<T: Decodable>(_ key: Key, or fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)) ?? fallback }
}

/// A picture that covers one line while your voice carries on.
struct Broll: Codable, Sendable, Equatable, Identifiable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        /// A simple animated picture that the app draws.
        case graphic
        /// A tight view of the demo.
        case closeup
        /// A real shot: yours to film, or a clip you dropped in.
        case film
    }

    enum Art: String, Codable, Sendable, CaseIterable {
        /// Things come together into one.
        case gather
        /// Old ways crossed out, and the better one.
        case before
        /// Up to four points.
        case list
        /// Only a few big words.
        case words
        /// One big number that counts up.
        case number
        /// Steps, one after the other.
        case flow
        /// Something typed into a box, letter by letter.
        case typing
    }

    var line: String
    var kind: Kind
    var idea: String
    var art: Art = .words
    var title = ""
    var items: [String] = []
    /// You approved it, so it is in the video.
    var use = false
    /// The clip that plays here, when it is one of yours.
    var clip = ""

    var id: String { line }

    /// What it takes to make it.
    var label: String {
        switch kind {
        case .graphic: "Claude makes it"
        case .closeup: "Close-up from your demo"
        case .film: clip.isEmpty ? "You film it" : "Your clip"
        }
    }
}

extension Broll {
    private enum CodingKeys: String, CodingKey { case line, kind, idea, art, title, items, use, clip }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(line: try c.decode(String.self, forKey: .line), kind: try c.decode(Kind.self, forKey: .kind), idea: c.value(.idea, or: ""),
                  art: c.value(.art, or: .words), title: c.value(.title, or: ""), items: c.value(.items, or: []), use: c.value(.use, or: false),
                  clip: c.value(.clip, or: ""))
    }
}

/// Something the Mac misheard in one line, and what you really said.
struct WordFix: Codable, Sendable, Equatable {
    var line: String
    var heard: String
    var meant: String
}

/// One version of a video.
struct Cut: Codable, Sendable, Equatable, Identifiable {
    var id: Int
    var shots: [Shot]
    var broll: [Broll] = []
    /// What the editor says it did.
    var said = ""
    /// One thing the editor asks of you.
    var ask = ""
    /// Misheard words that were put right along with this cut. The lines already have them.
    var fixes: [WordFix] = []
    /// You changed this one yourself.
    var byHand = false

    /// Everything you said, before anyone cut anything.
    var isRough: Bool { said == LocalCut.rough }

    /// `lines` also holds the clips that are in the cut.
    func duration(lines: [TakeLine]) -> Double {
        let byID = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return shots.reduce(0) { $0 + (byID[$1.line]?.trimmed(by: $1).duration ?? 0) / $1.speed }
    }

    /// B-roll whose line is in this cut, in the order it plays.
    var usableBroll: [Broll] {
        shots.compactMap { shot in broll.first { $0.line == shot.line } }
    }

    /// What was put right, for you to read. Each correction once, and empty when there were none.
    var fixesInWords: String {
        var each: [String] = []
        for fix in fixes {
            let text = "“\(fix.heard)” is now “\(fix.meant)”"
            if !each.contains(text) { each.append(text) }
        }
        return each.prefix(4).joined(separator: ", ") + (each.count > 4 ? ", and \(each.count - 4) more" : "")
    }
}

extension Cut {
    private enum CodingKeys: String, CodingKey { case id, shots, broll, said, ask, fixes, byHand }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: c.value(.id, or: 0), shots: try c.decode([Shot].self, forKey: .shots), broll: c.value(.broll, or: []), said: c.value(.said, or: ""),
                  ask: c.value(.ask, or: ""), fixes: c.value(.fixes, or: []), byHand: c.value(.byHand, or: false))
    }
}

/// Checks everything that comes from outside (Claude's answer, or a saved file) before it is used.
/// Unknown lines, odd values and repeated lines are dropped, never trusted.
enum CutCheck {
    /// `lines` also holds the clips that may be used.
    static func shots(_ shots: [Shot], lines: [TakeLine]) -> [Shot] {
        let byID = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return shots.compactMap { shot in
            guard let line = byID[shot.line], seen.insert(shot.line).inserted else { return nil }
            var s = shot
            s.speed = s.speed.isFinite ? min(max(s.speed, Shot.speedRange.lowerBound), Shot.speedRange.upperBound) : 1
            s.title = plain(s.title, limit: 48)
            s.chapter = plain(s.chapter, limit: 48)
            s.head = trim(s.head, other: 0, of: line)
            s.tail = trim(s.tail, other: s.head, of: line)
            return s
        }
    }

    /// How much can really go off one side of a line, when `other` is already off the other side.
    /// There is nothing before the start or after the end of a clip.
    static func trim(_ wanted: Double, other: Double, of line: TakeLine) -> Double {
        guard wanted.isFinite else { return 0 }
        let most = max(0, line.duration - max(0, other) - Shot.leastLeft)
        return min(max(wanted, line.isClip ? 0 : -Shot.mostExtra), most)
    }

    static let maxBroll = 40

    /// Close-ups only go on lines where something is shown. Nothing covers a clip that plays by itself.
    static func broll(_ items: [Broll], lines: [TakeLine]) -> [Broll] {
        let byID = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        let good: [Broll] = items.compactMap { item in
            var b = item
            if b.kind != .film || byID[b.clip]?.isClip != true { b.clip = "" }
            guard let line = byID[b.line], !line.isClip, b.kind != .closeup || line.isDemo, seen.insert(b.line).inserted else { return nil }
            b.idea = plain(b.idea, limit: 160)
            b.title = plain(b.title, limit: 48)
            b.items = b.items.prefix(4).map { plain($0, limit: b.art == .typing ? 140 : 32) }.filter { !$0.isEmpty }
            if b.idea.isEmpty { b.idea = b.title.isEmpty ? b.label : b.title }
            return b
        }
        return Array(good.prefix(maxBroll))
    }

    static let maxFixes = 300
    /// The most words on either side of a correction, and in a line after one.
    private static let fixWords = 6, lineWords = 40

    /// `lines` with misheard words put right, and which corrections were made. A word only changes
    /// when it really is in that line, and it keeps its place in time and the comma after it.
    static func putRight(_ fixes: [WordFix], in lines: [TakeLine]) -> (lines: [TakeLine], done: [WordFix]) {
        var lines = lines
        var done: [WordFix] = []
        for fix in fixes.prefix(maxFixes) {
            let heard = unmarked(fix.heard), meant = unmarked(fix.meant)
            let old = heard.split(whereSeparator: \.isWhitespace).map(bare)
            guard let index = lines.firstIndex(where: { $0.id == fix.line }), (1...fixWords).contains(old.count), !old.contains(""),
                  (1...fixWords).contains(meant.split(whereSeparator: \.isWhitespace).count) else { continue }

            var words = lines[index].words
            var at = 0
            while at + old.count <= words.count {
                let here = Array(words[at..<at + old.count])
                guard here.map({ bare($0.text) }) == old else {
                    at += 1
                    continue
                }
                let before = here[0].text.prefix { !isLetterOrDigit($0) }
                let after = String(here[old.count - 1].text.reversed().prefix { !isLetterOrDigit($0) }.reversed())
                var new = WordMaker.words(in: before + meant + after, start: here[0].start, end: here[old.count - 1].end)
                if new.count == here.count {
                    for i in new.indices { new[i] = SpokenWord(text: new[i].text, start: here[i].start, end: here[i].end) }
                }
                words.replaceSubrange(at..<at + old.count, with: new)
                at += new.count
            }
            guard words != lines[index].words, words.count <= lineWords else { continue }
            lines[index].words = words
            done.append(WordFix(line: fix.line, heard: heard, meant: meant))
        }
        return (lines, done)
    }

    private static func isLetterOrDigit(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// Without the quotes around it or the comma after it. Those stay as they are in the line.
    private static func unmarked(_ text: String) -> String {
        plain(text, limit: 60).replacingOccurrences(of: "^[\"“”'‘’(]+|[\"“”'‘’).,;:!?]+$", with: "", options: .regularExpression)
    }

    /// A word for comparing: small letters only, and nothing around it.
    private static func bare(_ word: some StringProtocol) -> String {
        word.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .alphanumerics.inverted).lowercased()
    }

    /// Control characters, and the ones that change the direction of a text.
    private static let bad = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "\u{202A}"..."\u{202E}"))
        .union(CharacterSet(charactersIn: "\u{2066}"..."\u{2069}"))

    /// One line of plain text, without any of those.
    static func plain(_ text: String, limit: Int) -> String {
        let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.map { bad.contains($0) ? " " : $0 }))
        let trimmed = cleaned.trimmingCharacters(in: .whitespaces)
        return trimmed.count <= limit ? trimmed : String(trimmed.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// The same for a text of more lines. It keeps its line breaks, and the spaces that a line starts with.
    static func text(_ text: String, limit: Int) -> String {
        // Some emoji are held together by one of these.
        let bad = bad.subtracting(CharacterSet(charactersIn: "\u{200C}\u{200D}"))
        var lines: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            var clean = String(String.UnicodeScalarView(line.replacingOccurrences(of: "\t", with: "    ").unicodeScalars.filter { !bad.contains($0) }))
            while clean.last?.isWhitespace == true { clean.removeLast() }
            // One empty line is enough.
            if !clean.isEmpty || lines.last?.isEmpty == false { lines.append(clean) }
        }
        if lines.last?.isEmpty == true { lines.removeLast() }
        return String(lines.joined(separator: "\n").prefix(limit))
    }
}

/// Cuts the app can make without Claude.
enum LocalCut {
    /// Everything you said, in order, with the pauses taken out.
    static func everything(lines: [TakeLine], hasFace: Bool, format: VideoFormat = .tall) -> Cut {
        Cut(id: 1, shots: lines.filter { !$0.isClip }.map { shot($0, hasFace: hasFace, format: format) }, said: rough)
    }

    static let rough = "This is everything you said, with the pauses taken out. Nothing else has been cut yet."

    /// `cut` with `line` put back where it was said.
    static func puttingBack(_ line: TakeLine, into cut: Cut, lines: [TakeLine], hasFace: Bool, format: VideoFormat = .tall) -> Cut {
        let order = Dictionary(lines.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        guard !cut.shots.contains(where: { $0.line == line.id }), let place = order[line.id] else { return cut }
        var new = cut
        let index = (cut.shots.lastIndex { (order[$0.line] ?? .max) < place }).map { $0 + 1 } ?? 0
        new.shots.insert(shot(line, hasFace: hasFace, format: format), at: index)
        return new
    }

    /// Shows the screen while you demo something, and your face when you just talk. In a full-size
    /// video the demo gets the whole picture, with you in the corner.
    static func shot(_ line: TakeLine, hasFace: Bool, format: VideoFormat) -> Shot {
        let demo: ShotLayout = format == .wide ? .screen : .split
        return Shot(line: line.id, layout: hasFace ? (line.isDemo ? demo : .face) : .alone, zoom: line.isDemo)
    }
}
