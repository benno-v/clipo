import CoreGraphics
import Foundation

/// Chooses which part of your screen goes on a thumbnail. All of it can't be read when the picture is small, so this is a
/// part with a lot to see, near what you pointed at, that cuts through as few words as possible.
enum ScreenPart {
    /// Three wide and two high, like the window that it comes in.
    static let shape = 1.5

    /// Your screen in little squares, and which of them have something in them.
    struct Map {
        static let columns = 96
        let rows: Int
        /// Words, buttons and pictures. There it changes both ways, across and down.
        let things: Squares
        /// Also the edges of windows and boxes, where it only changes one way.
        let edges: Squares

        /// From a small grey copy of your screen, with four dots across and four down in every square.
        init(rows: Int, grey: (_ x: Int, _ y: Int) -> UInt8) {
            var changes: [(across: Int, down: Int)] = []
            for y in 0..<rows {
                for x in 0..<Self.columns {
                    var across = 0, down = 0
                    for dot in 0..<16 {
                        let dx = x * 4 + dot % 4, dy = y * 4 + dot / 4, here = Int(grey(dx, dy))
                        if dx > 0 { across += abs(here - Int(grey(dx - 1, dy))) }
                        if dy > 0 { down += abs(here - Int(grey(dx, dy - 1))) }
                    }
                    changes.append((across, down))
                }
            }
            self.rows = rows
            things = Squares(columns: Self.columns, rows: rows) { min(changes[$1 * Self.columns + $0].across, changes[$1 * Self.columns + $0].down) > 48 }
            edges = Squares(columns: Self.columns, rows: rows) { max(changes[$1 * Self.columns + $0].across, changes[$1 * Self.columns + $0].down) > 48 }
        }
    }

    /// Counts the marked squares in any part of a map, without going past all of them again.
    struct Squares {
        private let wide: Int
        private var sums: [Int]

        init(columns: Int, rows: Int, isMarked: (_ x: Int, _ y: Int) -> Bool) {
            wide = columns + 1
            sums = Array(repeating: 0, count: wide * (rows + 1))
            for y in 0..<rows {
                for x in 0..<columns {
                    sums[(y + 1) * wide + x + 1] = (isMarked(x, y) ? 1 : 0) + sums[y * wide + x + 1] + sums[(y + 1) * wide + x] - sums[y * wide + x]
                }
            }
        }

        func count(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Int {
            sums[(y + h) * wide + x + w] - sums[y * wide + x + w] - sums[(y + h) * wide + x] + sums[y * wide + x]
        }
    }

    /// The best part, and how good it is. The pointer and the part go from 0 to 1 across the screen, from the top left.
    /// `points` is how wide the screen is for you.
    static func best(on map: Map, near pointer: CGPoint?, points: Double) -> (part: CGRect, good: Double) {
        let columns = Double(Map.columns), rows = Double(map.rows)
        let spot = CGPoint(x: (pointer?.x ?? 0.5) * columns, y: (pointer?.y ?? 0.5) * rows)
        // 640 points can still be read. It gets wider when a whole row only fits then.
        let usual = min(max(640 / max(points, 1), 0.3), 0.6)
        var best = (x: 0, y: 0, w: Map.columns, h: map.rows, good: -1.0)
        for more in [1, 1.15, 1.3, 1.45, 1.6] {
            let w = max(1, min(Int((columns * usual * more).rounded()), Map.columns, Int(rows * shape))), h = min(max(1, Int((Double(w) / shape).rounded())), map.rows)
            for y in 0...(map.rows - h) {
                for x in 0...(Map.columns - w) {
                    let good = good(x, y, w, h, on: map, spot)
                    if good > best.good { best = (x, y, w, h, good) }
                }
            }
        }
        let top = top(best.x, best.y, best.w, best.h, on: map)
        return (CGRect(x: Double(best.x) / columns, y: Double(top) / rows, width: Double(best.w) / columns, height: Double(best.h) / rows), best.good)
    }

    /// A little higher or lower, so that its top goes through as little as possible. That is where people look first, and half
    /// a title looks like a mistake.
    private static func top(_ x: Int, _ y: Int, _ w: Int, _ h: Int, on map: Map) -> Int {
        func cut(_ y: Int) -> Int { y == 0 ? 0 : map.edges.count(x, y, w, 1) }
        return (max(0, y - h / 6)...min(map.rows - h, y + h / 6)).min { (cut($0), abs($0 - y), $0) < (cut($1), abs($1 - y), $1) } ?? y
    }

    private static func good(_ x: Int, _ y: Int, _ w: Int, _ h: Int, on map: Map, _ spot: CGPoint) -> Double {
        let wide = Double(w), high = Double(h), top = max(1, Int((high * 0.6).rounded()))
        // The words of the thumbnail go over the bottom of it, so what is there counts less.
        let seen = Double(map.things.count(x, y, w, top)) + 0.4 * Double(map.things.count(x, y + top, w, h - top))
        // What is cut in half. That shows most at the left, where you start to read.
        var cut = 0.0
        if x > 0 { cut += 1.5 * Double(map.things.count(x, y, 1, h)) }
        if x + w < Map.columns { cut += 0.7 * Double(map.things.count(x + w - 1, y, 1, h)) }
        if y > 0 { cut += 0.7 * Double(map.things.count(x, y, w, 1)) }
        // The pointer should be in it, and not at the very edge.
        let left = Double(x) + wide * 0.08, right = Double(x) + wide * 0.92, upper = Double(y) + high * 0.08, lower = Double(y) + high * 0.92
        let far = hypot(max(left - spot.x, spot.x - right, 0), max(upper - spot.y, spot.y - lower, 0)) / Double(Map.columns)
        let near = max(1 - 1.6 * far, 0.05)
        // Nothing but background before it starts is a waste of room.
        let before = Double((0..<w).first { map.edges.count(x + $0, y, 1, top) > 2 } ?? 0) / wide
        let above = Double((0..<top).first { map.edges.count(x, y + $0, w, 1) > 2 } ?? 0) / high
        return (max(seen - cut, 0) / pow(wide * high, 0.6) + 0.001) * near * (1 - max(before - 0.08, 0) - max(above - 0.1, 0))
    }
}
