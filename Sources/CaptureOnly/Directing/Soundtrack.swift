@preconcurrency import AVFoundation
import Foundation

/// How loud the music is at every moment of a cut, and where the soft sounds go. Pure maths.
enum Soundtrack {
    struct Level: Sendable, Equatable {
        var t: Double
        var gain: Double
    }

    /// A stretch of a sound file, and when it plays.
    struct Piece: Sendable, Equatable {
        var start: Double
        var length: Double
        var end: Double { start + length }
    }

    /// The soft sounds that come with the app.
    enum Effect: String, CaseIterable, Sendable {
        /// When a picture comes up.
        case sweep
        /// When a title comes up.
        case tick
        /// When something on screen is clicked.
        case click

        /// The file inside the app. nil when the app wasn't packaged with make-app.sh.
        var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "m4a", subdirectory: "Sounds") }
        /// How far below your voice it is, in decibels.
        var below: Double { self == .sweep ? 15 : 12 }
        static let seconds = 0.6
    }

    /// Gaps shorter than this count as talking, so the music doesn't pump up and down.
    static let shortGap = 1.2
    /// How long the music takes to come in and to go out.
    static let fadeIn = 0.8, fadeOut = 1.8
    /// The music goes down just before you talk, and comes back a moment after.
    private static let duck = 0.25, wait = 0.3, back = 0.7

    // MARK: Music

    /// When someone talks. A clip that plays with its own sound counts as well.
    static func talk(in shots: [RenderShot], clipsWithSound: Set<String>) -> [ClosedRange<Double>] {
        var spans: [ClosedRange<Double>] = []
        for shot in shots {
            var from = shot.start, to = shot.end
            if shot.line.isClip {
                guard clipsWithSound.contains(shot.line.id) else { continue }
            } else {
                let words = shot.line.words.filter { $0.end > shot.line.start && $0.start < shot.takeEnd }
                guard let first = words.first, let last = words.last else { continue }
                func place(_ t: Double) -> Double { min(max(shot.start + (t - shot.line.start) / shot.speed, shot.start), shot.end) }
                (from, to) = (place(first.start), place(last.end))
            }
            guard to > from else { continue }
            if let last = spans.last, from - last.upperBound < shortGap {
                spans[spans.count - 1] = last.lowerBound...max(last.upperBound, to)
            } else {
                spans.append(from...to)
            }
        }
        return spans
    }

    /// The volume of the music: `under` while someone talks, up to `alone` when nobody does, in
    /// softly at the start and out at the end. The volume moves in a straight line between two levels.
    static func levels(talk: [ClosedRange<Double>], duration: Double, under: Double, alone: Double) -> [Level] {
        guard duration > 0 else { return [] }
        let coming = min(fadeIn, duration / 3), going = min(fadeOut, duration / 3)
        var times = [0, coming, duration - going, duration]
        for span in talk {
            times += [span.lowerBound - duck, span.lowerBound, span.upperBound + wait, span.upperBound + wait + back]
        }
        return Set(times.filter { (0...duration).contains($0) }).sorted().map { t in
            var free = 1.0
            for span in talk {
                if t < span.lowerBound {
                    free = min(free, (span.lowerBound - t) / duck)
                } else {
                    free = min(free, max(0, t - span.upperBound - wait) / back)
                }
            }
            let edge = min(1, t / coming, (duration - t) / going)
            return Level(t: t, gain: (under + (alone - under) * min(1, free)) * max(0, edge))
        }
    }

    static func gain(_ levels: [Level], at t: Double) -> Double {
        guard let next = levels.firstIndex(where: { $0.t >= t }) else { return levels.last?.gain ?? 0 }
        guard next > 0 else { return levels[0].gain }
        let a = levels[next - 1], b = levels[next]
        return a.gain + (b.gain - a.gain) * (b.t > a.t ? (t - a.t) / (b.t - a.t) : 1)
    }

    /// Music that is shorter than the video starts again `overlap` before it ends.
    static func pieces(song: Double, overlap: Double, until duration: Double) -> [Piece] {
        guard song > 0.5, duration > 0 else { return [] }
        let round = max(song - overlap, song / 2)
        return (0..<Int((duration / round).rounded(.up))).map { i in
            let start = Double(i) * round
            return Piece(start: start, length: min(song, duration - start))
        }
    }

    /// The volume during one piece. Your own music also fades over each place where it starts again.
    static func levels(for piece: Piece, of levels: [Level], fade: Double, isFirst: Bool, isLast: Bool) -> [Level] {
        let inside = levels.map(\.t).filter { $0 > piece.start && $0 < piece.end }
        let joins = fade > 0 ? [piece.start + fade, piece.end - fade].filter { $0 > piece.start && $0 < piece.end } : []
        return Set([piece.start, piece.end] + inside + joins).sorted().map { t in
            var share = 1.0
            if fade > 0 {
                if !isFirst { share = min(share, (t - piece.start) / fade) }
                if !isLast { share = min(share, (piece.end - t) / fade) }
            }
            return Level(t: t, gain: gain(levels, at: t) * min(max(share, 0), 1))
        }
    }

    /// The music's volume under talking. `loudness` goes from 0 (barely there) to 1 (close to your
    /// voice). `voice` and `music` are how loud the two files are, in decibels.
    static func under(loudness: Double, voice: Double, music: Double) -> Double {
        min(1, pow(10, (voice - 32 + 20 * loudness - music) / 20))
    }

    /// The music's volume when nobody talks: a good step up, but never louder than your voice is.
    static func alone(under: Double) -> Double { min(1, under * 2.2) }

    // MARK: Soft sounds

    static func effects(in timeline: CutTimeline) -> [(effect: Effect, t: Double)] {
        var all: [(effect: Effect, t: Double)] = timeline.signs.map { (.tick, $0.start) }
        for (i, shot) in timeline.shots.enumerated() {
            if shot.graphic != nil || (shot.isCovered && !shot.line.isClip && i > 0) { all.append((.sweep, max(0, shot.start - 0.05))) }
            guard shot.showsScreen, shot.graphic == nil || shot.isBeside else { continue }
            all += shot.line.clicks.map { (.click, shot.start + ($0.t - shot.line.start) / shot.speed) }
        }
        // Two of the same right after each other are one.
        var last: [Effect: Double] = [:]
        return all.sorted { $0.t < $1.t }.filter { item in
            guard item.t + 0.1 < timeline.duration, item.t - (last[item.effect] ?? -9) >= Effect.seconds else { return false }
            last[item.effect] = item.t
            return true
        }
    }
}

/// Remembers how loud each sound file is, so it is only measured once. The files never change.
actor Loudness {
    static let shared = Loudness()
    private var known: [URL: Double] = [:]

    /// The usual level of the loud parts, in decibels (0 is as loud as a file can be). nil without sound.
    func level(of file: URL) async -> Double? {
        if let level = known[file] { return level }
        guard let samples = try? await Transcriber.readSamples(file) else { return nil }
        let level = Self.typical(SpeechFinder.levels(samples: samples, sampleRate: Transcriber.sampleRate))
        known[file] = level
        return level
    }

    /// The average of everything that isn't a pause.
    static func typical(_ levels: [Float]) -> Double? {
        let sorted = levels.sorted()
        guard let loud = sorted.isEmpty ? nil : sorted[min(sorted.count - 1, sorted.count * 95 / 100)], loud > -60 else { return nil }
        let heard = levels.filter { $0 > loud - 20 }.map { pow(10, Double($0) / 10) }
        return 10 * log10(heard.reduce(0, +) / Double(heard.count))
    }
}
