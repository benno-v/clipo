import Foundation

/// One word you said. Times are seconds on the screen video's clock (0 = its first frame).
struct SpokenWord: Codable, Sendable, Equatable {
    var text: String
    var start: Double
    var end: Double
}

/// One mouse press. `x` and `y` go from 0 to 1 across the recorded screen (top-left origin).
struct TakeClick: Codable, Sendable, Equatable {
    var t: Double
    var x: Double
    var y: Double
}

/// One line of the take: a sentence or phrase you said, or a silent moment in which you clicked
/// something. A cut is a list of these lines. Times are on the screen video's clock.
struct TakeLine: Codable, Sendable, Equatable, Identifiable {
    var id: String
    var start: Double
    var end: Double
    var words: [SpokenWord]
    var clicks: [TakeClick]
    /// Where the pointer stopped, when it travelled. Something is probably being shown there.
    var rests: [TakeClick] = []

    var duration: Double { max(0, end - start) }
    var text: String { words.map(\.text).joined(separator: " ") }
    var isSilent: Bool { words.isEmpty }
    /// True when something on screen gets clicked during this line.
    var hasClick: Bool { !clicks.isEmpty }
    /// Where to look on the screen during this line, in order.
    var places: [TakeClick] { (clicks + rests).sorted { $0.t < $1.t } }
    /// Probably the demo, rather than you talking to the camera.
    var isDemo: Bool { !places.isEmpty }
    /// One of your own clips, which counts as a line of its own.
    var isClip: Bool { id.hasPrefix("c") }
    /// What the Directing room shows for this line.
    var label: String { isClip ? "Your clip" : (isSilent ? "Silent step on screen" : text) }

    /// The line without what you took off its start and its end.
    func trimmed(by shot: Shot) -> TakeLine {
        guard shot.head != 0 || shot.tail != 0 else { return self }
        var line = self
        line.start += shot.head
        line.end = max(line.start + 0.05, end - shot.tail)
        // A word that is mostly gone isn't in the captions either.
        line.words = words.filter { ($0.start + $0.end) / 2 >= line.start && ($0.start + $0.end) / 2 <= line.end }
        line.clicks = clicks.filter { $0.t >= line.start && $0.t < line.end }
        line.rests = rests.filter { $0.t < line.end }
        return line
    }
}

/// Turns timed words and mouse movement into lines.
enum LineMaker {
    /// A pause this long starts a new line.
    static let pause = 0.55
    static let maxWords = 16
    /// Air kept before and after a line, when there is room for it.
    static let lead = 0.12
    static let tail = 0.22
    /// A silent stretch at least this long, with a click in it, holds a step of the demo.
    static let silentStep = 1.2
    /// In the first and last seconds the mouse comes from this app's window, and goes back to it to
    /// stop. That movement shows nothing, and a silent click at the end is no step of the demo.
    static let settling = 3.0
    private typealias Span = (start: Double, end: Double, words: [SpokenWord])

    /// `beginning` is below 0 when the sound started before the screen video did.
    static func lines(words: [SpokenWord], mouse: MouseTrack, beginning: Double = 0, duration: Double) -> [TakeLine] {
        let length = duration.isFinite ? max(0, duration) : 0
        let beginning = beginning.isFinite ? min(0, beginning) : 0
        let words = words
            .filter { $0.start.isFinite && $0.end.isFinite && $0.start >= beginning && $0.start < length && $0.end >= $0.start
                && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }

        var groups: [[SpokenWord]] = []
        for word in words {
            if let group = groups.last, let last = group.last,
               word.start - last.end < pause, group.count < maxWords, !endsSentence(last.text) {
                groups[groups.count - 1].append(word)
            } else {
                groups.append([word])
            }
        }

        let settled = beginning + settling, leaving = length - settling
        let clicks = mouse.clicks.filter { $0.t < leaving }
        var spans: [Span] = []
        var edge = beginning   // where the line before this one ended
        for (i, group) in groups.enumerated() {
            let first = group[0].start
            let last = max(first, group.map(\.end).max() ?? first)
            let start = max(edge, first - lead)
            var end = min(last + tail, length)
            if i + 1 < groups.count {
                // Close together, the two lines share the gap between them.
                let gap = max(0, groups[i + 1][0].start - last)
                if gap < lead + tail { end = last + gap * tail / (lead + tail) }
            }
            end = max(end, start + 0.05)
            // Before your first word you are only getting ready.
            if i > 0 { for step in silentSteps(clicks, from: edge, to: start) { spans.append((step.start, step.end, [])) } }
            spans.append((start, end, group))
            edge = end
        }
        for step in silentSteps(clicks, from: edge, to: length) { spans.append((step.start, step.end, [])) }

        return spans.enumerated().map { i, span in
            TakeLine(id: "p\(i + 1)", start: span.start, end: span.end, words: span.words,
                     clicks: mouse.clicks.filter { $0.t >= span.start && $0.t < span.end },
                     rests: mouse.rests(from: max(span.start, settled), to: min(span.end, leaving)))
        }
    }

    /// Clicks you made without talking. Clicks close together are one step.
    private static func silentSteps(_ clicks: [TakeClick], from edge: Double, to limit: Double) -> [(start: Double, end: Double)] {
        guard limit - edge >= silentStep else { return [] }
        var steps: [(start: Double, end: Double)] = []
        for click in clicks where click.t > edge && click.t < limit {
            let start = max(edge, click.t - 0.6), end = min(limit, click.t + 1)
            if let last = steps.last, start <= last.end {
                steps[steps.count - 1].end = end
            } else {
                steps.append((start, end))
            }
        }
        return steps.filter { $0.end - $0.start > 0.3 }
    }

    private static func endsSentence(_ word: String) -> Bool {
        guard let last = word.last else { return false }
        return ".?!".contains(last)
    }
}

/// Recognised text into timed words.
enum WordMaker {
    /// Shares a stretch of time between the words in it, by their length.
    static func words(in text: String, start: Double, end: Double) -> [SpokenWord] {
        let parts = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let letters = parts.reduce(0) { $0 + $1.count }
        guard letters > 0 else { return [] }
        let each = max(0, end - start) / Double(letters)
        var at = start
        return parts.map { part in
            defer { at += each * Double(part.count) }
            return SpokenWord(text: part, start: at, end: at + each * Double(part.count))
        }
    }

    /// The words after you changed the text by hand. Words that stay keep their own time, and new
    /// ones share the time of what they replace.
    static func rewritten(_ words: [SpokenWord], to text: String) -> [SpokenWord] {
        let new = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = words.first, let last = words.last, !new.isEmpty else { return words }
        if new.count == words.count { return zip(words, new).map { SpokenWord(text: $1, start: $0.start, end: $0.end) } }
        var front = zip(words, new).prefix { $0.text == $1 }.count
        var back = zip(words.dropFirst(front).reversed(), new.dropFirst(front).reversed()).prefix { $0.text == $1 }.count
        // Words that were only added take some time from the one before them.
        if front + back == words.count { if front > 0 { front -= 1 } else { back -= 1 } }
        let start = front < words.count ? words[front].start : last.end, end = words.count - back > front ? words[words.count - back - 1].end : start
        let changed = Self.words(in: new[front..<(new.count - back)].joined(separator: " "), start: front == 0 ? first.start : start, end: end)
        return Array(words.prefix(front)) + changed + Array(words.suffix(back))
    }

    /// Punctuation that arrives on its own belongs to the word before it.
    static func tidy(_ words: [SpokenWord]) -> [SpokenWord] {
        words.reduce(into: []) { done, word in
            if !word.text.contains(where: { $0.isLetter || $0.isNumber }) {
                if !done.isEmpty { done[done.count - 1].text += word.text }
            } else {
                done.append(word)
            }
        }
    }
}

/// Finds the stretches with speech in a recording's sound, so each can be turned into words on
/// its own. Pure maths on loudness values.
enum SpeechFinder {
    /// Length of one loudness value in seconds.
    static let step = 0.02
    static let longest = 25.0

    /// Every word in a stretch of sound. After a pause of about two seconds the older engine starts over and forgets what came
    /// before, also when nothing comes after the pause. So a long start without words, in which there may be a voice, is cut
    /// in two until the pause after a sentence is short.
    static func allWords(in samples: ArraySlice<Int16>, sampleRate: Double, voice: Float,
                         listen: (ArraySlice<Int16>) async throws -> [SpokenWord]) async rethrows -> [SpokenWord] {
        let words = try await listen(samples), silent = words.first?.start ?? Double(samples.count) / sampleRate
        guard silent > 1.6, silent < 3600 else { return words }
        let before = samples.prefix(Int((silent - 0.05) * sampleRate)), levels = lasting(Self.levels(samples: Array(before), sampleRate: sampleRate))
        // A fan can be as loud as a voice, but it never gets quieter.
        guard let loudest = levels.max(), let quiet = levels.min(), loudest >= voice, loudest - quiet > 6 else { return words }
        let quietest = (levels.count / 3..<levels.count * 2 / 3).min { levels[$0] < levels[$1] } ?? 0
        let cut = before.startIndex + Int(Double(quietest) * step * sampleRate)
        let first = try? await allWords(in: before[..<cut], sampleRate: sampleRate, voice: voice, listen: listen)
        let second = try? await allWords(in: before[cut...], sampleRate: sampleRate, voice: voice, listen: listen)
        let later = Double(cut - before.startIndex) / sampleRate
        return (first ?? []) + (second ?? []).map { SpokenWord(text: $0.text, start: $0.start + later, end: $0.end + later) } + words
    }

    /// Loudness (decibels, 0 = full scale) for each `step` of 16-bit samples.
    static func levels(samples: [Int16], sampleRate: Double) -> [Float] {
        let size = max(1, Int(sampleRate * step))
        return stride(from: 0, to: samples.count, by: size).map { start in
            let end = min(start + size, samples.count)
            var sum = 0.0
            for i in start..<end { let v = Double(samples[i]) / 32768; sum += v * v }
            return Float(10 * log10(max(sum / Double(end - start), 1e-10)))
        }
    }

    /// The loudness that lasts: the middle value of a third of a second. A key that you press is over too soon to count, and a voice isn't.
    static func lasting(_ levels: [Float]) -> [Float] {
        levels.indices.map { i in
            let near = levels[max(0, i - 7)...min(levels.count - 1, i + 7)].sorted()
            return near[near.count / 2]
        }
    }

    /// How loud a voice in this recording is at least, in the loudness that lasts.
    static func voice(lasting: [Float]) -> Float { loud(lasting.sorted()) - 12 }

    private static func loud(_ sorted: [Float]) -> Float { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, sorted.count * 95 / 100)] }

    /// Ranges (seconds) with speech in them, none longer than about `longest`.
    static func ranges(levels: [Float]) -> [ClosedRange<Double>] {
        guard !levels.isEmpty else { return [] }
        let sorted = levels.sorted()
        let floor = sorted[sorted.count / 10], loud = Self.loud(sorted)
        guard loud > -55 else { return [] }
        // Part of the way from the room's own noise to normal speech.
        let threshold = min(max(floor + (loud - floor) * 0.3, -58), loud - 3)

        var spans: [(Int, Int)] = []
        for (i, level) in levels.enumerated() where level > threshold {
            if let last = spans.last, i - last.1 <= Int(0.5 / step) { spans[spans.count - 1].1 = i } else { spans.append((i, i)) }
        }
        spans = spans.filter { $0.1 - $0.0 >= Int(0.12 / step) }

        // A pause in which you type isn't quiet. It gets a stretch of its own, because the older engine forgets what comes
        // before a long pause.
        let lasting = Self.lasting(levels), voice = Self.voice(lasting: lasting)
        spans = spans.flatMap { span in
            var parts = [span], pause = 0, hasVoice = false
            func cut(around middle: Int) {
                let quietest = (middle - 10...middle + 10).min { levels[$0] < levels[$1] } ?? middle
                parts[parts.count - 1].1 = quietest
                parts.append((quietest + 1, span.1))
            }
            for i in span.0...span.1 {
                if lasting[i] >= voice {
                    if pause >= Int(1.6 / step) { cut(around: i - 25) }
                    (pause, hasVoice) = (0, true)
                } else {
                    pause += 1
                    if hasVoice, pause == Int(0.8 / step) {
                        cut(around: i - 15)
                        hasVoice = false
                    }
                }
            }
            return parts
        }

        let maxSteps = Int(longest / step)
        var pieces: [(Int, Int)] = []
        for var span in spans {
            // Someone who never pauses: split at the quietest moment in the second half.
            while span.1 - span.0 > maxSteps {
                let window = (span.0 + maxSteps / 2)..<(span.0 + maxSteps)
                let cut = window.min { levels[$0] < levels[$1] } ?? window.upperBound
                pieces.append((span.0, cut))
                span.0 = cut + 1
            }
            pieces.append(span)
        }
        let end = Double(levels.count) * step
        var ranges: [ClosedRange<Double>] = []
        for piece in pieces {
            let from = max(0, Double(piece.0) * step - 0.2), to = min(end, Double(piece.1 + 1) * step + 0.25)
            if let last = ranges.last, from < last.upperBound {
                // Split without a pause: the two meet in the middle, so no word is heard twice.
                let meet = (from + last.upperBound) / 2
                ranges[ranges.count - 1] = last.lowerBound...meet
                ranges.append(meet...to)
            } else {
                ranges.append(from...to)
            }
        }
        return ranges
    }
}
